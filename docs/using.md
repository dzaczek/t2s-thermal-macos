# Using the app

[← README](../README.md)

## Window layout

Version 1.4 uses a native AppKit workspace with four layout modes:
**Inspection**, **Electronics**, **Analysis** and **Presentation**. Modes preserve
measurements, tracking, calibration, plot selection and active recording sessions.
Inspection prioritises the sensor settings and uses a compact capture strip.
Electronics expands the measurement inspector and capture settings. Analysis
automatically adds a large history chart, even when plots are off or drawn on
the image; the original plot selection is preserved for the other modes.
Presentation hides the inspector and tool strip and maximises the image area.
**Inspector** and **Capture settings** restore those controls in one click.
Each mode remembers those panel choices for the current session.

The left strip contains the area/line drag tool, rotation and NUC. Clicking the
image still adds a point, and Shift reverses the drag tool. The right inspector
contains the measurement table, tracking, line analysis, emissivity, sensor
calibration and virtual-camera controls. Scroll the inspector to reach its lower
sections when the window is small.

Below the image, **Palette** exposes all six palettes and **Plots** offers
**Off / Above image / Below image / On image**. On-image plots are rendered
into the same frame used for photos, time-lapse, movies and the virtual camera.
Above/below plots are separate window panels. The Max/Min/Centre switches,
automatic/manual colour scale and hot/cold thresholds remain directly accessible.

Four persistent capture sections at the bottom contain **Photo**, **Video**,
**Time-lapse** and **Measurement log**. The photo CSV checkbox also controls
matrices saved with time-lapse photos. The independent CSV log records measurement
values over time. H.264 video currently contains the rendered image; full
temperature matrices for each movie frame remain a separate planned addition.
Version 1.5 adds beta RGB composition and motion-assisted camera alignment.

The toolbar retains quick calibration, NUC, photo and recording actions and can
still be customised. All existing menus and shortcuts remain available.

## Switching the thermal camera on and off

The top **IR ON · Stop / IR OFF · Start** button is visible in all four modes.
Stop releases the IR capture session, ends video, time-lapse and CSV logging,
cancels NUC and motion alignment, and clears live images, readings and charts.
Measurement objects, calibration and display settings are preserved. Start
reopens the camera without restarting the app; recording sessions must be started
again explicitly. The app still starts IR capture automatically at launch.
This stops the USB video stream; it does not cut USB power to the camera.
RGB has its own Start/Stop buttons in the alignment window. Combined rendering
requires live IR frames even if RGB capture remains on.

## Aligning an ordinary camera with thermal video (Beta)

Press **IR + RGB** on the left, or **Camera → Align RGB Camera… (Beta)**.
Select an ordinary camera and press **Start RGB**. The thermal camera and this
app's own virtual camera are excluded from the ordinary-camera list.

In **Mounting orientation**, set IR to **0° / 90° / 180° / 270°** and turn RGB
independently with **↺ 90° / Reset angle / ↻ 90°**. **RGB angle °** provides fine
adjustment. IR rotation turns the thermal data and measurement objects; RGB
rotation changes only the ordinary-camera image. The left-hand rotation tools
also turn IR only. The RGB reset button preserves translation, scale and IR
orientation. X/Y offsets follow the displayed IR axes.

Set both orientations before aligning. Changing either orientation cancels a
pending motion match; run the match again or adjust manually afterward. In
1.5.2 RGB no longer follows IR rotation, so recheck older alignments made with
rotated IR. Saved RGB settings include its angle; IR orientation remains a
session setting and starts at 0° when the app launches.

For different focal lengths or small mounting errors, adjust **RGB scale %**
between **10% and 1000%**: below 100% shrinks RGB, above 100% enlarges it.
**Fine correction · RGB only** offers angle steps of **0.05°**, scale steps of
**0.1 percentage point**, and X/Y steps of **0.25 IR pixel**. Exact decimal values
can also be typed into the fields. Fine values are preserved when changing
opacity or saving. The thermal temperature matrix and measurement coordinates
are not resampled by these RGB adjustments.

RGB is cropped to the displayed IR frame **after** scale, rotation and X/Y are
applied. The cameras' optical centres need not coincide: automatic calibration
estimates their relative translation at the working distance. The **← / ↑ / ↓ /
→ 1 px** buttons move RGB along the displayed IR axes for constant edge offsets;
the quarter-pixel buttons remain available for finer corrections.

**Keep IR view centre fixed when scaling RGB** is enabled when the panel opens.
It compensates X/Y as zoom changes so the RGB feature under the centre of the IR
view stays there, even when the physical cameras are offset. It does not reset
or assume equal optical centres. This applies to scale buttons and typed scale
values; disable it to scale about the translated RGB image centre. It affects
manual adjustment, not the automatic fit. A small residual fit error does not
exclude a systematic difference between the two palm-centre detectors: use
Blend and correct a constant visible offset with X/Y. A depth-dependent offset
is parallax and cannot be removed at every distance with a single 2-D transform.

Use a warm target with a clear edge and **Blend** at roughly 50% opacity. Match
scale first, then fine rotation and position, at the intended working distance.
This adjusts relative field of view and in-plane mounting angle; it does not
calibrate lens distortion or correct perspective and parallax across all depths.

Choose **RGB + temperature markers** for an ordinary-camera background with
thermal measurements, or **Blend IR + RGB** to inspect alignment of both images.
Composition happens before the renderer adds points, areas, line readouts and
on-image plots, so those overlays also reach PNG, time-lapse, MOV and the virtual
camera. Temperatures and CSV matrices still come exclusively from the IR sensor.

### Plane calibration (1.6, Beta)

For electronics on a fixed stand, choose **Plane** in the main tool strip or
**IR + RGB → Calibrate plane… (Beta)**. Both functions carry a **BETA** badge
in the main tool strip. Both cameras should face the same flat board.
Set their mounting orientations and focus first. Use features at the height of
the board, rather than a hand held above it.

1. Start IR and RGB, then **Freeze pair**. The editor keeps this pair still while
   you place points; the main live stream continues.
2. Click corresponding physical corners in the two images. Number 1 in RGB must
   identify the same corner as number 1 in IR. Use **4–30 pairs**, spread across
   the board. Drag a point to adjust it, right-click to remove its pair, or use
   **Undo last pair / Clear points**.
3. For automatic suggestions, select **Select board area** and drag a rectangle
   around the board in each image, then **Suggest board corners**. This detects
   a clear rectangular outline in each selected area, including opposite contrast
   polarities. It does not recognize arbitrary components or prove that both
   rectangles represent the same board. Check the proposed numbering and correct
   it manually. When a thermal outline is absent or several outlines are plausible,
   use manual points or a flat target visible in both cameras.
4. Press **Preview plane**. A homography corrects RGB perspective, rotation,
   scale and position together. The frozen preview blends the images, with RGB
   contours in pink and IR contours in cyan when the contour checkbox is enabled.
   The same transform is previewed in the main live Blend view.
5. Inspect agreement throughout the board. Four pairs define an exact transform;
   a near-zero residual with only four pairs is not independent validation. Extra
   points expose inconsistent correspondences. Singular configurations, excessive
   errors and transforms with a pole through the image are rejected.
6. Name the setup and **Save plane profile**. The most recent alignment is saved
   for that RGB camera. Closing the editor or **Cancel preview** restores an
   unaccepted preview, unless alignment was deliberately changed elsewhere.

The existing scalar RGB controls are disabled while a plane profile is active;
**Use hand / scale alignment** returns to the previous scale/rotation controls.
Opacity, display mode and capture functions stay available. Changing the displayed
IR quarter-turn transforms the plane mapping with it. A changed RGB aspect ratio
falls back to thermal view and asks for recalibration. Saved settings from earlier
versions remain readable; RGB still starts disabled after launching the app.

The projective warp affects RGB only and is used in live view, photos, time-lapse,
video and virtual-camera output before drawing measurement overlays. IR data and
CSV temperatures are unchanged. Recalibrate after moving the cameras, changing
focus or changing surface height. A single plane does not correct lens distortion
or align tall components at every depth.

### Hand-assisted alignment

For motion-assisted alignment:

1. Fix both cameras in place, facing the same scene, and set their independent
   orientations. Keep the background still.
2. Press **Auto-align with hand · 18 seconds**. For the first **2 seconds** keep
   the hand out of both views so the app can capture the empty background.
3. Show the whole hand at several positions left/right **and** above/below the
   centre. Pause for **one second** at each position to reduce the effect of
   camera latency. Keep the hand's pose and working distance steady and avoid
   clipping the palm at either camera's edge; the forearm may extend outside.
   The status shows IR/RGB detection and the number of paired observations.
   RGB recognises the wrist and four finger bases with the local Apple Vision
   hand-pose model at camera resolution. It uses the midpoint between wrist and
   finger bases as the palm centre; it no longer uses the thickest RGB foreground
   region, which can be a sleeve or background. Low-confidence landmarks and
   multiple hands are rejected. IR uses the palm core of the current warm
   silhouette, with positive change from the reference to exclude stationary
   warm objects. Cooling where a hand used to be no longer creates a second
   detected hand. Overlap with a hand accidentally captured in the reference
   does not cut holes in the current silhouette. Use a cooler, plain background;
   a hand held completely still in the reference must move before it can be
   distinguished from a static warm object.
   The cyan points should follow the same palm region in both views; keep the
   hand front-on and steady in shape. The different detectors can still disagree,
   so check the resulting overlay before saving. Vision runs on a separate queue
   without blocking thermal capture and does not send images to a server.
   Separate detector previews show the palm in green (accepted) or foreground in
   red (rejected), with a cyan palm centre. Each camera shows its rejection reason.
   Both previews now use the selected camera orientations, including RGB
   mirroring, and display the applied angles. Portrait views keep their aspect
   ratio. They show each camera's full frame; scale and position are inspected
   in the main Blend view. Calibration locks the IR orientation at Start and
   ignores delayed frames from an older orientation. The automatic fit solves
   the total RGB angle, including mounting rotation, rather than adding that
   angle a second time.
   Missing IR frames and unmatched RGB timing are reported separately from
   object-detection failures.
4. After collection, the app computes scale, angle and X/Y in the background.
   A reliable result is **applied automatically** in Blend mode at 50% opacity.
   An unsuccessful attempt preserves the previous alignment and explains what
   was missing. No manual preview click is needed.
   Motion coverage is assessed independently of mounting rotation, including
   smaller RGB motion with a wider lens. The fit still requires two-dimensional
   motion, consistent pairs, at most 5 IR pixels RMS error, and agreement on
   held-out pairs. Failures distinguish insufficient motion, inconsistent
   detections, excessive fitting error, failed validation and out-of-range
   transforms. **Copy calibration diagnostics** copies the last completed
   attempt's result, point coordinates and relative frame arrival times, without
   images. This report can help investigate real-camera failures; timing remains
   based on frame arrival, not synchronised exposure.
5. Finish with fine **+/−** adjustments if needed and **Save for this camera**.
   **Keep auto match** saves an unmodified automatic result. **Cancel** restores
   the alignment from before the automatic match, including after fine tweaks.

The IR detector isolates the dominant current warm silhouette and uses positive
change from the reference to exclude stationary objects, compensating for uniform
temperature drift. It finds a thick palm core instead of tracking the whole
forearm or rejecting a hand because its arm leaves the frame. It rejects
whole-scene changes, ambiguous large objects and palm centres too close to the
frame edge. A hand briefly held still after moving remains detected. IR uses
thermal segmentation; RGB uses anatomical hand landmarks. Use one hand with a
quiet background. A robust similarity fit
estimates translation, uniform scale, rotation and optional horizontal mirroring.
It requires motion in two directions and checks held-out observations. The
reported residual is a fit error in IR pixels, not a guarantee of physical
registration accuracy. Inspect the automatic overlay before saving it.

Manual X/Y, scale, rotation, mirroring and opacity remain available. Save them
with **Save for this camera**. Changing camera mounting, focus or working distance
may require realignment; a single similarity transform cannot correct parallax
for every depth in a three-dimensional scene.

Timing uses a bounded buffer and nearest **arrival-time** pairing, with optional
RGB time offset and tolerance. This is software pairing, not hardware-synchronised
exposure. Unmatched/stale RGB frames fall back to the thermal image with a notice.
RGB starts only when requested; closing the alignment panel does not stop it.
Use **Stop RGB** to release the ordinary camera.

## Measurement tools

**Click the image to drop a spot; drag to draw whichever of area or line is
selected.** Pick that with **Drag creates** in the toolbar or under
**View ▸ Drag Creates** — and holding ⇧shift inverts it, so the other tool is
always one modifier away without changing the mode. The control bar under the
image spells out what the current setting does.

- A **spot** (`Sp1`, `Sp2`, ...) reports the average of its 3x3 neighbourhood,
  not one pixel. Single-pixel readout on this sensor jitters by around a degree.
- An **area** (`Ar1`, `Ar2`, ...) reports min / average / max.
- A **line** (`Li1`, `Li2`, ...) reports min / average / **median** / max.
- **Area markers** and **Line markers** in the Measurements panel independently
  control the markers for each kind of object. Enable **Max** and/or **Min** and
  enter a count, or use the steppers, from **1 to 20** for each. For example,
  show **3 Max + 2 Min**, or disable Min and show **6 Max**. Counts apply to every
  object of that kind. Disabling a family remembers its count and leaves the
  measurement statistics, CSV log and plots intact. These settings are separate
  from the frame-wide Max / Min / Centre buttons.
- Max markers are red, Min markers blue, with rank and temperature labels.
  Both use distinct local features; broad equal-temperature plateaus count once.
  Fewer available features means fewer markers than requested.
- **Crossings** optionally adds yellow markers where a line crosses its own
  average (**Avg**) or median (**Med**), with a separate count; **Off** hides them.
  These can be used together with Max and Min. All marker families appear in
  the shared rendered image, including photos, videos and virtual camera output.

- Selecting a row and setting **Emissivity** overrides it for that object only,
  for a scene with two materials in one frame (bare metal reads far too cold
  next to painted steel). Blank means "use the camera-wide value". The override
  is applied host-side; the camera keeps its own setting.

## Tracking an object

A measurement normally covers a fixed set of pixels, which is fine for a wall
and useless for a hand. Select the object in the list and press **Track** (in
the side panel, in the toolbar, or **⌘T**) and it becomes sticky: it follows
whatever it was placed on.

There is no motion data in a thermal frame, so this works by remembering the
shape of the heat under the object and looking for it again nearby in each new
frame. Both the remembered patch and the frame have their own average removed
before they are compared, so a room that warms up, a range change or a NUC
shifts everything together without breaking the match.

- A tracked object is drawn **green** and marked `◎` in the list.
- If it loses what it was following, it turns **amber**, goes dashed and says
  `track lost`. It stays where it last saw the object rather than sliding onto
  whatever looks least wrong. It picks the object up again by itself if it
  comes back to roughly the same place.
- Tracking something with no contrast is refused rather than done badly. A
  blank patch of wall has nothing to lock onto, and the app says so instead of
  letting the marker wander.
- A spot is only 3x3, far too small to match on, so the patch that gets
  remembered is bigger than the object carrying it — about 15x15 pixels.

**View ▸ Stop Tracking Everything** pins everything back down.

## Rotating the image

Three buttons in the toolbar: **↺**, **Reset**, **↻**. Or **⌘[**, **⌘]** and
**⌘\\**. Each turn is 90°, and Reset goes back to the camera's own orientation.

The turn is applied to the temperatures before anything is measured or drawn,
which is why the labels stay upright, clicks land where you point, and your
measurement objects rotate with the picture and stay on what they were
measuring. On its side the image is portrait, so it is scaled to fit with bars
either side — the published frame keeps its size, and the virtual camera in
Teams or Zoom does not have to renegotiate anything.

Two things are reset by a turn, because both hold a picture of the old
orientation: the new hot/cold spot baseline, and any tracking templates (those
re-seed themselves on the next frame).

Rotation is not remembered between launches — the mounting changes with the
job, and a rotation carried over from last time is more surprising than useful.

### Why crossings for avg/median, and local features for Max/Min

Taking the N highest readings along a line is useless: they all land on the
same hot spot, one pixel apart. So **Max/Min** looks for *local* extrema, and
**avg/med** marks where the profile crosses that value -- for those two,
"nearest the average" would again pile every marker onto one stretch, whereas
crossings are distinct places.

Feature selection:

- Equal-temperature plateaus are grouped before comparing their neighbours.
  Areas use all eight neighbours inside the selected area; lines use neighbouring
  samples along the profile. A completely flat object produces one marker per
  enabled family. Features are ranked by temperature and kept spatially apart.
- A crossing needs a **strict sign change**. Counting a sample that merely sits
  on the target turned a flat wall -- exactly where the median tends to land --
  into a crossing at every pixel.
- Separation is measured **along the profile**, not by frame pixel index. On any
  line that is not horizontal, consecutive samples differ by about a row width,
  so an index test never fires and the markers pile onto one spot.

If a profile has fewer distinct features than you asked for, you get fewer
markers rather than invented ones.

## Built-in markers

The hottest and coldest markers report the **true** extremes of the frame and
sit on the pixel they came from.

They did not always. They used to clip to the 1st and 99th percentile so that a
single noisy pixel could not dominate, which threw away any object smaller than
1% of the frame, or 491 pixels of 49152. A soldering iron at 60 °C in a 20 °C
room was reported as 20 °C, with the marker parked on pixel zero. Single-pixel
noise is already handled by the 5x5 blur and the dead-pixel repair, so the
clipping was doing harm and no good.

One consequence worth knowing: with **Colour Scale: Auto**, one small very hot
thing now stretches the palette across the whole frame and everything else goes
dark. That is what a thermal camera should do, and **Manual** is there for when
you would rather keep the contrast on the background.


**max / min / centre** are toggled under **View > Markers**. Turning one off removes its
marker, its plot trace and its CSV column together -- what is on screen is what
is plotted and logged. The global max in particular is worth hiding once you
have placed your own objects, since it tends to latch onto a reflection.

## New hot / cold spots

**View > Highlight New Hot / Cold Spots** outlines areas that changed by more than the
given threshold, in a dashed red (hotter) or cyan (colder) box labelled with
the peak difference -- visually distinct from the solid boxes of placed
objects.

The baseline is captured the moment you tick the box, then drifts slowly (~45s
time constant). So "new" means *recently changed*: a spot that has been hot
since you started is not flagged, one that just appeared is, and one that stays
hot fades out of the highlight once the baseline catches up. Untick and tick
again to re-baseline on the scene as it is now.

Regions smaller than 12 connected pixels are ignored, so sensor noise does not
register as a spot.

## Live plot

**View > Live Plot** places a temperature-vs-time chart **above** or **below** the
image, or draws a small sparkline **next to each point** (that last one is
rendered into the frame itself, so it also reaches the virtual camera). The
chart holds two minutes and autoscales its temperature axis -- a trend of a few
tenths of a degree is what you are watching for, and a fixed axis flattens it
into a straight line.

Everything visible is plotted: enabled built-in markers plus every measurement
object (spots by value, areas by average).

## CSV logging over time

**Start CSV Log** appends a row every N seconds to
`T2S_log_<timestamp>.csv`: `timestamp`, `elapsed_s`, then one column per
visible marker and object (areas get `_min`, `_avg` and `_max`).

Columns are fixed when the log starts, so an object placed later is not logged
-- a CSV whose header stops matching its rows halfway down is worse than one
that misses a late addition. Stop and restart the log to pick up new objects.

This is separate from the per-photo CSV: that one is a single frame's 256x192
matrix, this one is a time series of the measurement objects.

## Level/span and alarms

**View > Temperature Range > Auto** re-stretches the colour ramp to each frame. That is why a
thermally flat scene looks like static, and why the picture flickers when
something hot enters the frame. **Manual** pins the ramp to a fixed
min/max in °C, which is the standard fix and makes small differences readable.

**alarm > / alarm <** paint everything above/below a threshold flat red/blue
(an isotherm). Leave blank for off.

## Saving

Everything goes to **~/Pictures/T2S+ Thermal**.

- **Save Photo** (⌘S) writes a PNG. With **+ CSV** ticked it also writes the
  full 256x192 temperature matrix, which is what makes the capture radiometric
  -- a PNG is only a picture, the CSV stays measurable afterwards.
- **Record Video** (⇧⌘R) writes H.264 .mov. Frames are stamped with real
  elapsed time, so a dropped frame becomes a pause rather than speeding the
  video up.
- **Time-lapse** saves a still every N seconds for M minutes, then stops
  itself. It reuses the CSV setting.

## Calibrating the native app

The shutter offset is solved against one known temperature and then persisted
to `shutter_offset.json` **in the App Group container**, so it survives
restarts.

Do not copy the Python prototype's `shutter_offset.json` over it. Both solve
for the same physical quantity, but the value that comes out depends on the
camera state at the moment you calibrate, so a number solved in one is not
meaningful in the other -- calibrate the Swift app once with ⌘K instead.

### Choosing references and checking the result

Use an independently measured **surface** temperature. A forehead is not a
known 36°C reference: the camera sees skin or hair, not internal body
temperature. A shiny metal pot wall reflects its surroundings and can read
much colder than the water inside. Water and skin have high emissivity, while
bare shiny metal behaves very differently; see
[FLIR's explanation of emissivity](https://www.flir.com/en-ca/discover/professional-tools/how-does-emissivity-affect-thermal-imaging/).

For a practical check in the normal range (−20 to 120°C):

1. Let the camera warm up until the readings settle, then run **Recalibrate Sensor**.
2. If a previous pair spoiled the scene, use **Reset Calibration for This Range**.
3. Use room-temperature and warm water as two references, measuring their
   temperatures with a contact thermometer. Aim at the water surface, away
   from the rim, at a near-perpendicular angle. Stir before measuring and
   recheck the temperature as the warm water cools. The water patch must fill
   substantially more than the 5×5-pixel smoothing footprint around the centre.
4. Check a third, independently measured reference between the two, and one
   near the lowest temperature you intend to measure. Matching the two fitted
   points alone does not demonstrate accuracy elsewhere.

The app starts with global emissivity 0.95, distance 1 m, and air/reflected
temperature 20°C. These are assumptions, not measurements. Per-object
emissivity changes that object's readout, but **does not change the centre
crosshair used for calibration**. Do not compensate for one shiny object's
emissivity by stretching the whole scene's calibration.

Two-point correction is `displayed = scale × model + bias`. For example,
mapping existing readings 36→36°C and 60→90°C gives `2.25 × reading − 45`:
20°C becomes 0°C and 18°C becomes −4.5°C. This is correct arithmetic for an
unsuitable pair of references, not evidence that the room is freezing.
Colour is also relative when auto-range is on: dark means the colder end of
the current palette, not a known room temperature.

Each reference now uses raw counts and metadata captured together when its
dialog is confirmed. Previously, the metadata was taken before opening the
first dialog and reused for later samples, so sensor drift or a metadata
update could distort the fitted scale. Existing stored fits are not repaired
automatically; reset and measure them again.

## Measurement range

The camera has two hardware ranges, **−20 to 120 °C** and **−20 to 450 °C**,
under **Camera ▸ Measurement Range**. They are not a clamp on the same data:
the camera reports different calibration metadata for each, and the decoder
needs different corrections for each.

The app sets the range explicitly at startup rather than inheriting whatever
the camera was last left in, because decoding a frame against the wrong range
gives confidently wrong numbers. Measured on this unit, the same room read
23.6–26.4 °C in the normal range and 77–189 °C in the high range with the
normal-range maths applied.

**Each range needs its own calibration, and its own NUC.** Both are stored per
range and the flat-field reference is dropped automatically when you switch,
because it is raw sensor counts and those differ between ranges by thousands.
Carrying one across would make the image nonsense. So after switching: run
**Recalibrate Sensor** again, then calibrate.

### The high range is not calibrated out of the box

Its readings are **not valid** until you measure the correction yourself, and
the overlay says so in yellow while that is the case.

The correction factor upstream carries a `TODO verify these`, and it is not
guessable from outside. Two attempts to estimate it here from scene spans gave
0.039 and then 1.26, an order of magnitude apart, because each was comparing
different scenes. So the app applies no correction by default: an obviously
wrong number is safer than a plausible wrong one.

**Camera ▸ Calibrate with Two References…** measures it. Aim the crosshair at
something cool, type its temperature, then at something hot and type that. Two
points fix the scale and the offset exactly, and the result is stored for that
range. Use independently measured surfaces with similar high emissivity;
see the reference procedure above. Do not use guessed forehead or pot-wall
temperatures. The fit is an empirical correction; accuracy outside the two
references requires separate checking.

The two temperatures have to be at least 5 °C apart. Entering the same value
twice fits a horizontal line, which renders every pixel as one flat temperature
and looks exactly like a dead camera. The app refuses such a fit rather than
saving it, and **Camera ▸ Reset Calibration for This Range** undoes a bad one.

### If ⌘K gives a wildly wrong reading

Ask for 28 °C and get −22, and the culprit is a stored two-point calibration
that the one-point solve was ignoring. That is fixed, but if a bad pair is
already saved, **Camera ▸ Reset Calibration for This Range** clears it and puts
the range back to defaults.

### When the high range is worth using

Only when the target is hotter than the normal range reaches. It spreads the
same 14 bits over 470 °C instead of 140, trading resolution for reach: the same
room scene gave 1376 counts of raw variation in the normal range and 60 in the
high one. A hot object still stands out clearly, but the background detail
around it does not.

For anything up to about 120 °C, which is most work, stay in the normal range.

## Calibration

**This app uses irpythermal.py's own physics-based temperature formula**
(`get_temp_table()`), which computes absolute temperature from this specific
unit's real factory calibration constants (`cal_00`..`cal_05`, read from the
camera's own metadata every frame) -- not an approximation. That wasn't
always true here: an earlier version of this app abandoned that formula
because it produced NaN across ~3800 of its 16384 entries and wasn't even
monotonic. Both problems traced to the same root cause, confirmed against
the real camera:

- `irpythermal.py`'s parameter setters (`set_emissivity` etc.) never call
  the separate `save_parameters()` command (UVC `0x80FF`) needed to actually
  commit a change, so emissivity was silently stuck at a bogus factory
  default (`0.02` -- near-mirror reflectivity, physically implausible).
  Calling `save_parameters()` right after fixes it (this app does so at
  startup) -- and with a sane emissivity, the NaN count dropped to zero.
- The remaining broken input is `camera.offset_temp_shutter`, a correction
  hook the library already defines for its own known-bad shutter-temperature
  reading on this V2 hardware (the library author: *"I was unable to
  determine the logic... left that as hard coded room temperature"*). Once
  emissivity was fixed, sweeping this value produced a clean, monotonic,
  smoothly-varying, plausible temperature curve with a stable, tight
  min/max spread -- the real calibration working correctly for the first
  time in this whole investigation, not a guessed slope.

- **On startup**, `offset_temp_shutter` defaults to `76.0`
  (`DEFAULT_SHUTTER_OFFSET` in `thermal_view.py`), measured to give a
  plausible ~20C in one test session. This gets you a believable image
  immediately, at the cost of accuracy until you calibrate.
- **`k`**: point the center crosshair at something of known temperature,
  type the real value in (right there in the app window). The app solves
  for the `offset_temp_shutter` value that makes the center read that
  temperature (Newton's method over a few frames, since the relationship
  isn't exactly 1:1 -- confirmed empirically), typically converging in well
  under a second.
- **The solved value is saved** to `shutter_offset.json` and auto-loaded on
  every future launch as the new starting guess. Unlike a sensor-electronics
  property, though, there's no strong guarantee this value is stable across
  sessions (it corrects a register the library's own author couldn't fully
  characterize) -- treat it as a good starting point that may still need a
  quick `k` touch-up, not a guaranteed-permanent fix.
- **`c` — hardware shutter/NUC recalibration**: the real per-pixel flat-field
  correction, done by briefly closing the camera's physical shutter. Run this
  if the image looks noisy/patterned, or after the camera's been running a
  while and drifted. Uses `calibrate_hardware()` rather than
  `irpythermal.py`'s own `camera.calibrate()` -- that function assumes the
  shutter is fully closed after a fixed ~1.5-2s delay before capturing a
  single frame as its reference, but shutter timing here is highly variable
  (confirmed empirically: 0.15s-7.6s just to *reopen*), and when that
  assumption is wrong the reference captures a still-transitioning or
  partially-open view. Confirmed live: this produced 823 "dead pixels"
  forming one contiguous block -- real scene content misread as sensor
  defects, then permanently smeared into every later frame by the library's
  own inpainting correction. `calibrate_hardware()` instead waits for the
  raw signal to actually go uniform (low, sustained std) before trusting
  it, and -- as a hard safety net regardless of whether that wait was
  enough -- refuses to apply dead-pixel correction at all if the flagged
  count is implausibly high (real defects here have never exceeded ~20
  pixels; a run flagging more skips the correction and tells you, rather
  than risk corrupting the image). The app waits for the shutter to
  physically reopen before showing frames again, which can itself take a
  few seconds for the same reason (times out after 20s with a warning
  instead of silently giving up early).

## Known limitation: sensor noise on low-contrast scenes

This sensor's own per-pixel readout noise is high enough that, pointed at a
thermally uniform scene, the auto-contrast display stretch can turn it into
near-structureless static -- confirmed directly: a real scene became
indistinguishable salt-and-pepper noise when the frame's real dynamic range
was very small. A 20-frame-averaged NUC reference (vs `irpythermal.py`'s
default single-frame reference) only reduced it ~30%, so it's not primarily
a calibration artifact; a light 5x5 Gaussian blur before display (`smooth_
frame()` in `thermal_view.py`) recovers real structure much more
effectively (~50% noise reduction, confirmed) and is what every commercial
thermal camera does for exactly this reason. Numeric readouts are computed
from this same smoothed frame, so they stay consistent with what's on
screen. Residual noise will still be more visible on a scene with very
little real temperature variation -- that's the sensor's actual noise floor
showing through, not a bug.
- **`e` — emissivity**: sends a real, working command (confirmed above) --
  but only the *first* emissivity change in a session reliably takes effect.
  Changing it again was confirmed to apply on an unpredictable delay (one
  test read back a value set by an *already-exited* earlier script), so
  there's no reliable way to confirm success or failure for an in-session
  change, and the app says so rather than guessing. For a value you can
  count on, set it once at launch: `python3 thermal_view.py --emissivity
  0.95`.
