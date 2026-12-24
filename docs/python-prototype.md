# The Python prototype

[← README](../README.md)

## Setup

```
python3 -m venv venv && source venv/bin/activate
pip install -r requirements.txt
```

The native viewer needs none of these Python dependencies. The prototype
uses FFmpeg for capture and a small command-line utility for USB control.
Build it from the included Objective-C sources with Xcode Command Line Tools.

```bash
brew install ffmpeg
mkdir -p vendor/uvc-util/build
bash vendor/uvc-util/build.sh
```

Quit the native viewer or stop IR before starting the prototype.

## Run

```
source venv/bin/activate
python3 thermal_view.py
```

The camera is found by name ("T2S+"), not a fixed index -- macOS's
AVFoundation device ordering isn't stable across runs, so don't hardcode one.
If auto-detection ever picks the wrong device, force it with
`--device <n>` using whatever index `ffmpeg -f avfoundation -list_devices
true -i ""` currently shows for it.

**Do not run with `sudo`** -- root does not hold the same camera (TCC)
permission as your normal user, and it changes AVFoundation's device
enumeration entirely.

Startup takes up to ~20 seconds: the camera stabilizes and runs an initial
shutter/NUC calibration, and its physical shutter stays closed for another
1-2 seconds afterward (the app waits this out automatically before showing
the first frame). This is normal -- the library prints progress throughout.

macOS will prompt for camera permission the first time -- allow it.

### Keyboard controls

| Key | Action |
|---|---|
| `p` / `o` | Next / previous color gradient |
| `1`-`6` | Jump directly to a gradient (Ironbow, White Hot, Black Hot, Rainbow, Hot, Inferno) |
| `k` | Calibrate: type the known real temperature at the center crosshair (typed directly in the app window). Takes a few frames while it solves for the right correction -- see Calibration below |
| `c` | Hardware recalibration: closes the shutter and re-runs flat-field (NUC) correction |
| `e` | Attempt to change emissivity (0.01-1.0) on the sensor -- best-effort, see Calibration |
| `r` | Reset to the default starting guess |
| `h` | Toggle this shortcut list on screen |
| `q` / `Esc` | Quit |

The max temperature (red marker), min temperature (blue marker, both robust
to single dead/noisy pixels -- see Calibration) and center spot (white
marker) are always shown, plus a color scale bar on the right edge labeled
with the current frame's min/max.

## Calibration

The prototype starts from its own shutter offset, initially 76, and stores
corrections in a local `shutter_offset.json`. Use **k** with an independently
measured uniform target. **c** acquires a new flat-field reference.
The **e** command may take effect late. For repeatability set emissivity at
startup, for example `python3 thermal_view.py --emissivity 0.95`. These
settings are separate from the native app's App Group. Use the
[native calibration procedure](using.md#calibrating-the-native-app) in Swift.
