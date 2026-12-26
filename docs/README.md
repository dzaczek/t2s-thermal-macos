# T2S+ Thermal Camera · 1.6.3 Beta

[Project home](../README.md) · [Latest release](https://github.com/dzaczek/t2s-thermal-macos/releases/tag/v1.6.3-beta) · [Polski](start-pl.md) · [Changes](../CHANGELOG.md)

## First measurement

1. Use macOS 14 or later on an Intel or Apple Silicon Mac with a T2S+ (`1514:0001`) or T2S+_R (`04b4:0100`)
   camera. Download the DMG and `SHA256SUMS.txt` into the same directory.
   In that directory, run `shasum -a 256 -c SHA256SUMS.txt`. Expect `OK`.
2. Quit any previous copy. Drag **T2SCamera** into **Applications**, eject
   the disk image and connect the camera. Launch from Applications and allow
   access to the camera. The optional virtual camera is a separate setup.
3. Leave **Camera → Temperature Engine → Standard** and the normal range
   selected. Hold still with some temperature contrast in view. The shutter
   briefly closes during non-uniformity correction (NUC). If IR is off, use
   **IR OFF · Start**.
4. After warm-up, repeat NUC. Aim the centre at a large uniform matte target
   and use **⌘K** with its independently measured surface temperature. Check
   a second surface at a different temperature. Without a reference, treat
   readings as indicative.
5. Click for a spot. Drag for an area, or select **View → Drag Creates → Line**.
   Save a PNG and optional matrix with **⌘S**. Use **⇧⌘O** to reveal output.

## Upgrading from 1.6.1

**Repeat normal-range calibration.** The app now follows sensor temperature
and stores a new correction under `fpa_offset_v1`. Legacy normal offsets
and fits stay on disk but are ignored. Re-measure any two-point fit. Standard
keeps high-range settings separately. Check them before use and always
reset and recalibrate when switching to another unit.

Empirical profiles last one shutter cycle. Switching back to Standard keeps
a valid profile in memory until NUC, range change, IR stop or app exit.
Stop video, time-lapse and logging before switching engines. Recreate ΔT
baselines and start new logs after changing the measurement setup.

## Choose a workflow

| Task | Guide |
|---|---|
| Compare components and monitor temperature changes | [Measurements](using.md#measurement-tools) · [Tracking](using.md#tracking-an-object) · [ΔT](using.md#comparing-temperatures-δt) |
| Align RGB and thermal views on a fixed workbench | [Plane calibration](using.md#plane-calibration-16-beta) · [Hand alignment](using.md#hand-assisted-alignment) |
| Inspect a wall from inside a heated room | [Building tools and assumptions](using.md#thermal-bridges-in-buildings) |
| Choose a temperature engine | [Standard and Empirical](using.md#choosing-the-temperature-engine) · [Ranges](using.md#measurement-range) |
| Improve visibility | [Display settings](using.md#clearer-picture) · [AI benchmarks](upscaling.md) |
| Share a video feed | [Virtual camera setup](how-it-works.md#virtual-camera) |
| Investigate a suspect reading | [Snapshot replay](using.md#replaying-a-measurement-offline) · [Validation](algorithm-validation.md) |
| Build, test or contribute | [Architecture](how-it-works.md) · [Build and release](building.md) · [Python prototype](python-prototype.md) |

## Keyboard reference

| Shortcut | Native app action |
|---|---|
| ⌘1 through ⌘6 | Switch palette |
| ⌘R | Repeat shutter correction and discard any Empirical profile |
| ⌘K / ⇧⌘K | Standard one-point / two-point calibration |
| ⌘S | Save photo |
| ⇧⌘R | Start or stop recording |
| ⇧⌘O | Open output folder |
| Shift while dragging | Swap area and line for this gesture |

## Files and privacy

The native app writes captures to `~/Pictures/T2S+ Thermal`. Check your
disk space before long recordings. Stopping IR ends active recording and
logging. The optional RGB source has its own stop control.

| Output | Contents and interpretation |
|---|---|
| PNG | Rendered view, including overlays and any RGB composition. AI enlargement changes the view only. |
| Photo CSV | Headerless grid in °C, two decimals, top row first. 256 columns × 192 rows or the transposed dimensions when turned. Blank cells are unavailable. Object emissivity overrides do not replace matrix values. |
| Time-lapse | Timed stills with optional matrices. SwinIR-light applies only to a manually saved photo. |
| H.264 MOV | Rendered video with elapsed timestamps. No temperature matrix per video frame. |
| Measurement log CSV | Timestamp, elapsed seconds and the columns selected when logging starts. Missing values are blank. Restart logging after adding objects. |
| Radiometry JSON | One raw thermal frame, device metadata, shutter reference, rotation and calibration fields. May include device identifiers. Empirical adds profile points. An unavailable centre can be absent. |

The app and extension share the latest rendered BGRA frame in an App Group.
Standard calibration lives there in `shutter_offset.json`. RGB alignment is
kept in local preferences per RGB device. The thermal app starts with
publishing enabled. When the extension is active, camera clients may see
the composed picture, including RGB and labels. Disable **Camera → Publish
to Virtual Camera** for private work. Review files before sharing them.
See [security and reporting](../SECURITY.md).

## Troubleshooting

| Symptom | First checks |
|---|---|
| No IR frame | Confirm the device in System Information → USB, allow camera access in Privacy & Security, stop competing capture apps and restart IR. Check the data cable. |
| NUC failed or grey preview | Keep the camera stationary with both warmer and cooler objects visible. Press ⌘R and wait for the shutter to reopen. |
| Drift warning | Let the camera settle, repeat NUC, then verify the reference. NUC invalidates Empirical. |
| Implausible temperature | Check the physical range, target finish and reflected heat. Reset that range if a stored calibration is unsuitable. Check a different reference after fitting. |
| Empirical will not accept a point | Fill the central patch, avoid edges and clipping, hold still for at least 15 frames. Check point ordering and spacing. Use Standard when you lack independent targets. |
| Hatching or missing extrema | Some samples are invalid. Measure a valid patch or change the calibrated span. See [partial frames](using.md#choosing-the-temperature-engine). |
| Missing AI label | Wait for model loading. Check whether the frame is partial or SwinIR-light is selected. It runs on Save Photo only. |
| Virtual camera absent or grey | Launch the installed copy, activate the extension from the app menu, approve it in System Settings, check publishing and restart the client. Verify the active version with `systemextensionsctl list`. |
| RGB alignment fails away from the board | A plane fit is valid at its reference depth. Recheck rotation, mirror, timing, camera position and points excluded from the fit. |

Report ordinary bugs in [Issues](https://github.com/dzaczek/t2s-thermal-macos/issues).
Include the version and build from About, macOS version, processor, range,
engine, steps and expected result. Keep private captures and identifiers
out of public reports. Use [private reporting](../SECURITY.md) for security issues.
