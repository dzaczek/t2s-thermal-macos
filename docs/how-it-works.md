# How it works

[← README](../README.md)

## Supported hardware

| | |
|---|---|
| Camera | Xinfrared / Xtherm **T2S+** (also sold as InfiRay T2S+), hardware revision **V2** |
| USB identity | `0x1514:0x0001` — macOS reports `UVC Camera VendorID_5396 ProductID_1` |
| Sensor | 256×192 microbolometer, plus 4 rows of metadata = 256×196 frames |
| Stream | YUY2 (`yuvs`), fixed **25 fps**, one format only |
| macOS | 14.0 or later (the camera extension needs `.external` device support) |
| Mac | Apple Silicon and Intel; developed and tested on Apple Silicon |

Other cameras and hardware revisions need independent validation. The parser
assumes this resolution and metadata layout. Calibrate each unit separately.

## From raw counts to temperature

```mermaid
flowchart TD
    A[USB control via IOKit] --> B[AVFoundation yuvs capture]
    B --> C[Validate image and metadata]
    C --> D[Shutter reference and defect correction]
    D --> E[Standard count lookup]
    D --> F[Empirical signed signal curve]
    E --> G[Temperature grid and validity]
    F --> G
    G --> H[Measurements, alerts, CSV and history]
    G --> I[Display enhancement and palette]
    I --> J[Renderer and overlay]
    H --> J
    K[Optional RGB stream] --> J
    J --> L[Window, PNG, H.264 and virtual camera]
```

1. **Capture.** `ThermalCapture` requests native YUY2 buffers, checks the
   dimensions, pixel format and row stride, and copies the words row by row.
   The first 49,152 words hold 14-bit counts. Four trailing rows hold device
   parameters. The Swift app uses AVFoundation directly. Only the
   [Python prototype](python-prototype.md) uses FFmpeg and uvc-util.
2. **Control.** `UVCControl` addresses the UVC Zoom Absolute selector on
   camera terminal 1. Raw mode uses `0x8004`, normal and high ranges use
   `0x8020` and `0x8021`, and `0x8000` closes the shutter. The app sends
   the parameter commit command `0x80FF` and checks reported emissivity,
   distance and air/reflected temperatures in later frames.
3. **NUC.** `ShutterSequence` compares changes in 16×16 tile means with
   the open scene. It collects up to 15 stable closed frames and requires at
   least five and a confirmed reopening. `Calibration` averages the reference.
   The low-tail defect heuristic is capped at 50 flagged pixels to avoid
   inpainting large regions after a bad shutter transition. Flagged pixels
   are candidates for correction. Their count can change between NUC cycles.
4. **Standard.** The normal-range shutter estimate follows focal plane array
   (FPA) temperature plus the saved correction. A corrected count is the raw
   value minus its shutter reference plus `cal00 − 170`. High range uses the
   reference mean as pedestal and a separate absolute shutter estimate.
   Counts are rounded, bounded to 14 bits and smoothed with a separable 5×5
   kernel. `ThermalDecoder` builds a 16,384-entry table using the unit's
   coefficients, transmittance, emissivity, reflected radiation and distance
   correction. The model derives from
   [IR-Py-Thermal](https://github.com/diminDDL/IR-Py-Thermal). A distinct
   emissivity needs its own lookup. Invalid object overrides produce no
   reading. A failed main lookup suppresses the entire frame.
5. **Empirical.** The raw input and shutter reference yield signed fractional
   differences without the Standard pedestal or table. A monotone cubic
   converts the filtered signal within three measured anchors. Two withheld
   targets check the fit. Saturation or an out-of-span signal can invalidate
   part of a frame. See [profile limits](using.md#choosing-the-temperature-engine).
6. **Measurement and display.** Rotation applies to the sensor grid. Spot,
   area and line statistics, ΔT, tracking and CSV use the measured grid.
   Colour scaling, optional smoothing, [neural enlargement](upscaling.md)
   and RGB composition affect presentation. Inline plots are embedded
   in the render. Docked charts are separate window panels.

## Changing the processing pipeline

The capture queue serialises frame handling. Replacing `onFrame` drains the
previous handler. Use `betweenFrames` for synchronous calibration changes from
outside that queue. The controller checks a generation ID before delivering
queued updates to AppKit. Frame snapshots cross queues under `frameLock`.
A range or engine change must invalidate incompatible references, histories
and baselines. Keep invalid measurements out of alarms and CSV values.

See [validation](algorithm-validation.md) for regression tests and physical
limits, and the [developer guide](building.md) for signing and packaging.

### Virtual camera

The app writes each rendered frame into the App Group container
`<TeamID>.cat.sysop.t2scamera`, and a CoreMediaIO camera extension bundled
inside the app publishes that as **"T2S+ Thermal Camera"**.

Install it once via the app menu -> *Install / Manage Camera Extension...* ->
**Activate**, then approve it in System Settings -> General -> Login Items &
Extensions -> Camera Extensions. The virtual camera only produces live frames
while the app is running (it shows mid-grey otherwise).

Because the app itself is sandboxed, it needs `com.apple.security.device.camera`
and `com.apple.security.device.usb`. Without the camera entitlement
`AVCaptureSession` yields no frames *and no error*, which looks exactly like a
dead camera.

### Render resolution

The frame is rendered at **1716x1152** and shown in the window downscaled by
two. That is driven by the virtual camera, not the window: a video-call client
scales the feed up into its tile, and at the old 858x576 the readouts came out
unreadable. Overlay text and strokes are scaled by 2.6 rather than 2, so they
also take up more of the frame than they used to -- sharpness alone does not
help in a small tile.

**Changing the render size means re-activating the extension.** The extension
hard-codes the frame size in `Config.swift` (`fixedCamWidth`/`fixedCamHeight`)
and must match the app exactly; if it does not, it rejects every frame and
publishes flat grey. After changing it:

```bash
./build.sh
/Applications/T2SCamera.app/Contents/MacOS/T2SCamera --activate-extension
```

Check with `systemextensionsctl list` that the new build number is the one
marked `[activated enabled]`. The superseded copy sits at `[terminated waiting
to uninstall on reboot]`, which is normal.

Cost of the larger render, measured: 11.9ms -> 15.5ms per frame, still 25.2
frames arriving and 25.2 processed, so nothing is dropped.

### Using a different unit of the same camera

Recalibrate when switching cameras. Standard stores settings per range without a serial number key.

**Portable, because it comes from the camera itself:** the factory calibration
constants `cal00..cal05`, the FPA and shutter readings, emissivity and the
atmospheric parameters are all read out of each frame's own metadata rows, so
another unit brings its own. The NUC reference and the dead-pixel map are
rebuilt per unit by **Recalibrate Sensor**.

**Not portable: `shutter_offset.json`.** It corrects this hardware revision's
unusable shutter-temperature register and is solved against a known
temperature, so its value belongs to the unit (and to the conditions) it was
solved on. Copying it to another camera gives confidently wrong readings.
Use **Camera → Reset Calibration for This Range** and recalibrate for each range you use.

**Device matching** no longer depends on the name. The app looks for USB
`VendorID_5396 ProductID_1` (0x1514:0x0001), falling back to any device
advertising a 256x196 format, and only then to the name "T2S+". That survives a
unit or firmware revision that names itself differently, and it cannot latch
onto our own virtual camera, which is 1716x1152.

**Model-level constants** in `ThermalDecoder` (`fpaOffset`, `fpaDivisor`,
`cal00Offset`) come from irpythermal's 256-wide profile, so they hold for this
sensor family but not for a different resolution.

Untested: only one physical unit was ever available here, so the above is
reasoning from where each value comes from, not from two cameras side by side.

## Files

### Native app (`camera_extension/`)

- `T2SCameraApp/` -- the Swift app: `ThermalCapture` (AVFoundation),
  `ThermalDecoder` (metadata + temperature table), `UVCControl` (IOKit register
  writes), `Palettes`, `ThermalProcessor`, `ThermalRenderer`, `Calibration`,
  `VirtualCameraFeed`, `ThermalViewController`, `ExtensionInstaller`
- `EmpiricalRadiometry.swift` holds profile validation and conversion.
  `Measurements.swift`, `ObjectTracker.swift`, `TemperatureComparison.swift`
  and `BuildingAnalysis.swift` consume measurement data.
- `VisibleCamera.swift`, `RGBAlignmentPanel.swift`, `PlaneAlignment.swift`
  and `ContourOverlay.swift` handle optional second-camera composition.
- `DisplayEnhancer.swift`, `SuperResolution.swift` and `Models/` handle
  display-only processing. `Recorder.swift` owns the output formats.
- `Tests/` contains standalone regression runners and snapshot replay.
- `T2SCameraExtension/` -- the CoreMediaIO camera extension that publishes the
  virtual camera
- `project.yml` / `build.sh` -- xcodegen project and one-shot build + install
- `make_icon.swift` -- generates the app icon set

### Python prototype

- `thermal_view.py` -- the app: capture loop, calibration solver, palettes,
  overlay, calibration UI
- `irpythermal.py` -- vendored library: frame capture, hardware calibration/
  control, AND its physics-based temperature formula (see Calibration above
  for what it took to make that formula trustworthy on this camera);
  unmodified except a 3-line NumPy 2.x compatibility fix (see its own
  comments -- upstream was written against NumPy 1.x; `python_int |
  numpy.uint8` now raises `OverflowError` instead of upcasting)
- `t2s_capture.py` -- the ffmpeg + uvc-util shim described above
- `vendor/uvc-util/` -- vendored native control-sending tool
- `shutter_offset.json` -- your calibrated `offset_temp_shutter` value,
  created after your first `k` calibration; delete it to go back to the
  built-in guess
