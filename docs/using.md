# Using the app

[← README](../README.md)

## Window layout

The native AppKit workspace has five modes.
**Inspection**, **Electronics**, **Analysis**, **Presentation** and **Building**. Modes preserve
measurements, tracking, calibration, plot selection and active recording sessions.
Inspection prioritises the sensor settings and uses a compact capture strip.
Electronics expands the measurement inspector and capture settings. Analysis
automatically adds a large history chart, even when plots are off or drawn on
the image; the original plot selection is preserved for the other modes.
Presentation hides the inspector and tool strip and maximises the image area.
**Inspector** and **Capture settings** restore those controls in one click.
Each mode remembers those panel choices for the current session.
Building adds the [thermal bridge tools](#thermal-bridges-in-buildings).

The left strip contains the area/line drag tool, rotation and NUC. Clicking the
image still adds a point, and Shift reverses the drag tool. The right inspector
contains the measurement table, tracking, line analysis, emissivity, sensor
calibration and virtual-camera controls. Click a section's title to fold or
unfold it; the app remembers the choice. Scroll the inspector to reach its lower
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
RGB composition and motion-assisted camera alignment are available in beta.

The toolbar retains quick calibration, NUC, photo and recording actions and can
still be customised. All existing menus and shortcuts remain available.

## Switching the thermal camera on and off

The top **IR ON · Stop / IR OFF · Start** button is visible in all five modes.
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

Use **Blend 50%** to see edges in both images at once. The opacity percentage
is the thermal contribution. **Setup** controls orientation, **Flat surface**
opens the point editor, **Hand** tracks a moving palm, **Fine tune** adjusts
position and scale, and **Timing** controls frame pairing.

In **Setup → Mounting orientation**, set IR to **0° / 90° / 180° / 270°** and turn RGB
independently with **↺ 90° / Reset angle / ↻ 90°**. **RGB angle °** provides fine
adjustment. IR rotation turns the thermal data and measurement objects; RGB
rotation changes only the ordinary-camera image. The left-hand rotation tools
also turn IR only. The RGB reset button preserves translation, scale and IR
orientation. X/Y offsets follow the displayed IR axes.

Set both orientations before aligning. Changing either orientation cancels a
pending motion match; run the match again or adjust manually afterward.
RGB no longer follows IR rotation, so recheck older alignments made with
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

**Thermal + RGB contours** keeps the thermal picture at full strength and draws
only the edges of the ordinary camera's picture over it, dark on one side and
light on the other, so labels and component outlines show on any palette. The
slider becomes **Contour strength** in this mode. It uses the same alignment as
Blend: align first, then switch. Automatic hand and plane matching switch back
to Blend to show the result. Without a matching RGB frame you see plain thermal.

### Plane calibration (1.6, Beta)

For electronics on a fixed stand, choose **Plane** in the main tool strip or
**IR + RGB → Flat surface → Calibrate plane… (Beta)**. Both functions carry a **BETA** badge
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
   points expose inconsistent correspondences. With six or more pairs, the
   editor can diagnose a rejected fit by leaving out one pair at a time.
   If a single pair stands out, both views highlight it in orange. Check
   its number and drag the misplaced point before previewing again.
   All points remain in the fit until you edit or remove them.
   Singular configurations, excessive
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
2. Open **Hand** and press **Auto-align with hand · 18 seconds**. For the first **2 seconds** keep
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

## Choosing the temperature engine

Use **Camera → Temperature Engine** or the **Sensor & temperature** panel.
Standard is the default and keeps its existing calibration. Empirical is
experimental. It estimates temperature for a specific material, distance,
environment, hardware range and shutter cycle. It has no model to correct for
a different surface finish, reflected radiation or a change of distance.
Measurements with custom emissivity have no empirical reading.

1. Let the camera warm up, then complete NUC. Stop recording, time-lapse
   and CSV logging. Prepare large uniform targets of the same matte material.
   Measure each surface independently. The live preview during setup can
   still be using the previous engine.
2. Choose **Build Five-Point Profile…**. Keep the central 9×9 pixels well
   inside the uniform target and hold steady for at least 15 frames. Enter
   the cold, middle and hot references in that order. Each interval must
   span at least 6°C and 32 counts. Allow margin beyond the expected readings.
3. Use two separate checks, one in the middle half of each temperature
   interval. Leave at least 3°C and 16 counts to either adjacent anchor.
   Enter the actual reference temperature even if it differs from the prompt.
   If a check fails, investigate the setup before repeating it. Never adjust
   the input just to pass.
4. The three anchors determine a monotone cubic curve. Each check must agree
   within 2°C. The camera sensor temperatures at NUC, during calibration and
   in the current frame must fit within a 1°C span. These thresholds screen
   for problems. They do not establish physical accuracy.
5. Use **Camera → Temperature Engine → Verify Current Profile…** with a fresh
   reference inside the span before and after a measurement series. A valid
   comparison reports measured minus reference temperature without refitting.
   An absolute error above 2°C discards the profile and restores Standard.
   An unavailable check gives no evidence of accuracy.

The profile expires on NUC, range change or camera stop. You can switch
between engines within that session. The one- and two-reference controls
apply to Standard only.

Hatched pixels are outside the profile or have clipped input in the 5×5
filter footprint. They are blank in CSV. Areas or lines touching them have
no value. The centre remains available if valid. Global extrema, whole-image
building summaries, building isotherm lines and enhanced rendering are withheld
on partial frames. The colour scale still uses the valid range unless set
manually. If no pixels qualify or the sensor drifts too far the whole frame
is rejected. Raw snapshots retain the five calibration points and signed
centre count when available. Python replay only supports Standard.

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

## Comparing temperatures (ΔT)

The **Compare ΔT** card in the inspector shows how much warmer or colder each
object is than a reference, for example three phases of one breaker:

- Pick an **object** as the reference, or press **Save current as baseline** to
  compare every object with its own value at that moment.
- A point uses its average. An area or line uses its **maximum**, because an
  average hides a small overheated spot.
- The difference appears in the **ΔT** column, beside the object on the image
  (`Δ+7.2`) and as `<object>_dT` in a CSV log started while comparison is on.
- Once a difference reaches **Alarm at ±** for one second, the object turns red.
  The alarm clears below the greater of half the limit and the limit minus 0.5°C. **Sound** adds one beep when it starts.

A lost track, a removed reference or an invalid frame shows `—` and no alarm.
The baseline is not kept between launches, and it is cleared by a NUC, a range
change or a calibration, since those shift every reading. Changing an object's
emissivity removes that object from the baseline.

## Clearer picture

**Reduce noise**, **Enhance detail** and **Auto contrast**, in **Picture** and in the
**View** menu, change only the picture. Temperatures, markers, thresholds and
CSV files keep using the original values.

- **Reduce noise** averages parts of the scene that hold still. Changes above
  about 1.5 °C show at once, so strong motion leaves no trail; fainter moving
  objects can lag for a few frames.
- **Auto contrast** gives more colours to the temperatures that fill most of the
  picture, so one hot spot no longer flattens the rest. Equal colour steps then
  are not equal temperature steps: the scale bar gets extra labels with the
  exact temperatures and the image says `AUTO CONTRAST`. A scene spanning less
  than about 2.5 °C stays linear, so noise is not stretched.
- **Enhance detail** raises local contrast. Colours then no longer match the
  scale bar exactly, so the image says `DETAIL ENHANCED`.

**AI upscale ×2**, in the same two places, draws the picture at 512×384 with a
neural network that runs on this Mac. The image then says `AI UPSCALED` and
names the network. It is off by default.

| Network | Live picture | Saved photo |
|---|---|---|
| **SPAN** | yes | yes |
| **RLFN** | yes | yes |
| **SwinIR-light** | no, too slow | **Save Photo** only, not time-lapse |

The networks learned from ordinary photographs, so the detail they add is a
guess. Do not use it to decide whether a small defect exists. Every reading,
threshold and CSV still comes from the original 256×192 pixels. The first use
takes a few seconds to load; until then the normal picture is shown. If a
network fails, the app returns to the normal picture and says so.

`tools/superres/compare.py` compares the networks with plain interpolation on
complete Standard radiometry snapshots and matrices. See [upscaling](upscaling.md) for results and reproduction instructions.

## Thermal bridges in buildings

The **Building** mode looks for thermal bridges: places where a wall, ceiling or
corner lets heat out faster than its surroundings. Its tools exist only in that
mode, and leaving it switches them off. They assume a wall between warm and cold
air, so they say nothing about electronics or anything else that makes heat.

Look **from inside a heated room, in winter**, with at least 10 °C between
inside and outside. Calibrate first: with 20 °C between them, a 2 °C error
shifts fRsi by 0.1. Then enter the indoor and outdoor temperature and the indoor
humidity. Until the needed values are there, the normal picture stays.

- **Thermal bridges (fRsi)** paints orange what is below the limit.
  fRsi = (surface − outdoor) / (indoor − outdoor): 1 is as warm as the room, 0
  as cold as outside. The adjustable default of 0.72 is an inspection aid.
  Choose an appropriate threshold for the building under study.
- **Mould & condensation** paints yellow where the air at the surface reaches
  80 % humidity and blue where water condenses.
- **Heat loss (estimate)** shows W/m² as (indoor − surface) / 0.13, with more
  loss drawn hotter. 0.13 m²K/W is the standard indoor surface resistance of a
  wall. Draughts, radiators and furniture change it, so compare places rather
  than trust the number.
- **Isotherms** draws lines of equal temperature. They crowd together at a
  thermal bridge. Over a wide range the spacing doubles until the lines fit; the
  image names the spacing used.

The card shows the coldest place in the selected measurement, or in the whole
picture. Glass, bare metal and reflections give false results. Use this to find
places to check, not as an energy audit.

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

**View → Colour Scale → Auto** re-stretches the colour ramp to each frame. That is why a
thermally flat scene looks like static, and why the picture flickers when
something hot enters the frame. **Manual** pins the ramp to a fixed
min/max in °C, which is the standard fix and makes small differences readable.

**alarm > / alarm <** paint everything above/below a threshold flat red/blue
(an isotherm). Leave blank for off.

## Saving

Everything goes to **~/Pictures/T2S+ Thermal**.

- **Save Photo** (⌘S) writes a PNG. With **+ CSV** ticked it also writes the
  temperature matrix in display orientation. It has 256 columns and 192 rows
  at 0° or 180°, and 192 columns and 256 rows at 90° or 270°. Missing empirical
  readings are empty cells. A PNG contains the rendered view.
- **Record Video** (⇧⌘R) writes H.264 .mov. Frames are stamped with real
  elapsed time, so a dropped frame becomes a pause rather than speeding the
  video up.
- **Time-lapse** saves a still every N seconds for M minutes, then stops
  itself. It reuses the CSV setting. [File formats and privacy](README.md#files-and-privacy) covers all outputs.

## Calibrating the native app

These steps apply to **Standard**. For the experimental engine, follow
[Choosing the temperature engine](#choosing-the-temperature-engine).

In the normal range (up to 120°C), the app estimates shutter temperature
from the focal-plane sensor, following [thermaLab's V2 model](https://github.com/thezenox/thermaLab/blob/d807d8f/docs/cameras.md).
The closed-shutter reference is aligned to the current frame's factory
zero-contrast count (cal00 minus 170). Automatic NUC runs at startup and after a hardware range change. Keep the camera still facing a scene with thermal contrast.
If the shutter transition is missed, press ⌘R to retry before measuring.

Wait for the five latest centre readings to span at most 1°C within one second.
After warm-up, press ⌘K to measure a residual correction against a known
surface. The app saves this in the App Group's `shutter_offset.json`.
Older normal-range offsets and two-point fits remain stored but are ignored.
Repeat any two-point calibration. High-range calibration is stored separately.
The Python prototype uses a different shutter model.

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

**Each range needs its own calibration and NUC.** Calibration parameters
are saved per range. The shutter reference is acquired again on every
start and range change. Keep the camera still facing a scene with thermal
contrast until NUC completes. The line under the NUC button in the inspector
shows how far the sensor temperature has moved since then. From 1 °C every NUC
button turns orange and the overlay recommends another NUC (⌘R); from 2 °C, or
when a NUC failed, the buttons turn red. This is sensor drift, not an estimate
of the measurement error.

In the high range, if frames arrive but the app cannot confirm NUC or decode
temperatures, **Hi Preview** shows the live sensor image without a temperature
scale. Press **⌘R** to retry NUC with a scene that has thermal contrast.
Photos, video, time-lapse, virtual output, RGB overlays and upscaling
remain available while a preview image is visible. Preview photos have no
temperature CSV. Active CSV logs skip unavailable readings and resume
automatically. Temperature alarms and analysis require valid measurements.
If NUC failed, repeat it before collecting calibration references.

**Reduce noise** starts enabled in Hi and averages small changes across frames.
Hi Preview also limits the influence of isolated hot or cold pixels on the
colour range. These display changes leave temperature samples untouched.

### Replaying a measurement offline

Choose **Camera ▸ Save Radiometry Snapshot**. Finder reveals a JSON file in
the output folder. It contains the thermal scene, raw device metadata
(including possible serial number), shutter reference, rotation and model
settings. It has no RGB image. Only share it if that content is appropriate.
The snapshot also works after a rejected frame, but a missing reference or
missing accepted centre reading prevents a full comparison.

From the repository root with the Python dependencies installed, run
`venv/bin/python camera_extension/Tests/replay.py /path/to/radiometry-….json`.
For Standard snapshots this recomputes the centre count and temperature with the Python decoder. Empirical snapshots use a different signal and are rejected by this tool.
Agreement checks software consistency. Compare the result separately with
an independently measured surface temperature.

### The high range is not calibrated out of the box

Until a two-reference calibration is available, the Standard engine shows
**Hi Preview** without temperature readings. The camera still updates the
centre sample so you can calibrate using the preview.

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

## A noisy picture on a nearly uniform scene

Auto range spreads small differences across the whole palette. Set a fixed
colour scale, repeat NUC with some contrast in view, then compare the same
area over time. Use **Reduce Noise** for the view. Check readings with the
temperature log. The Python prototype has [its own controls](python-prototype.md).

## Switching cameras

Connect one camera of each model at most. When both are present the app
prefers the original T2S+. Calibration is stored separately for each model,
reported USB serial number and range. Cameras of the same model with missing
or identical serial numbers share settings. Check against reference targets
when changing units. The first original T2S+ selected after upgrade inherits
the previous calibration. Connect your previously calibrated unit first.
