<div align="center">

<img src="docs/images/icon.png" width="112" alt="T2S+ Thermal Camera app icon">

# T2S+ Thermal Camera

**See, measure and record heat on your Mac.**<br>
A native macOS app for Xinfrared / Xtherm T2S+ thermal cameras.

[![Latest release](https://img.shields.io/github/v/release/dzaczek/t2s-thermal-macos?style=flat&color=E8590C)](https://github.com/dzaczek/t2s-thermal-macos/releases/latest)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-111111?style=flat&logo=apple)
![Intel and Apple Silicon](https://img.shields.io/badge/Mac-Intel%20%7C%20Apple%20Silicon-555555?style=flat)
[![GPLv3 licence](https://img.shields.io/badge/licence-GPLv3-3B82F6?style=flat)](LICENSE)
[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-support-FFDD00?style=flat&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/dzaczek)

[**Download stable**](https://github.com/dzaczek/t2s-thermal-macos/releases/latest)
· [Documentation](docs/README.md)
· [Po polsku](docs/start-pl.md)
· [Release notes](CHANGELOG.md)

<img src="docs/app.png" alt="Inspection workspace showing a warm laptop keyboard with spot and area measurements and on-image temperature plots">

</div>

> [!IMPORTANT]
> **Upgrading from 1.6.1 or earlier?** Repeat your normal-range calibration after warm-up.
> Older normal-range offsets and two-point fits are ignored.
> See the [upgrade checklist](docs/README.md#upgrading-from-161).

## Android alpha

**Hardware untested** · [Download the Android alpha](https://github.com/dzaczek/t2s-thermal-macos/releases/tag/android-v0.1.0-alpha01)

[Android 10+ alpha and build instructions (Polish)](android/README.md) · Includes a simulated scene and experimental USB support. Camera capture and temperature accuracy still need hardware validation.

## Features

### Measure anything in the frame

<img src="docs/images/inspector.png" width="280" align="right" alt="Measurement inspector with minimum, average and maximum values for each object">

- **Spots, areas and lines** with live min, average and max
- **1–20 Max and Min markers** per area or line
- **Object tracking** that follows a hand, a face or a switch, and tells you
  when it loses it
- **Emissivity per object**, for bare metal next to painted steel
- **ΔT alarms** against another object or a saved baseline
- **Hot and cold thresholds**, plus highlighting for anything that has just
  warmed up or cooled down
- **Temperature plots** beside the image or right on top of it

[Measurement guide →](docs/using.md#measurement-tools)

<br clear="right">

### A workspace for each job

**Inspection**, shown above, gives you a large image with sensor settings close
at hand. The other four rearrange the window around the task and keep your
measurements in place.

<table>
<tr>
<td width="50%"><img src="docs/images/electronics.png" alt="Electronics workspace with markers, comparison and capture panels"></td>
<td width="50%"><img src="docs/images/analysis.png" alt="Analysis workspace with a two-minute temperature chart below the image"></td>
</tr>
<tr>
<td valign="top"><b>Electronics</b><br>Compare components, track them and flag new hot or cold areas</td>
<td valign="top"><b>Analysis</b><br>Watch temperature change over time on a large chart</td>
</tr>
<tr>
<td><img src="docs/images/presentation.png" alt="Presentation workspace with an enlarged thermal image"></td>
<td><img src="docs/images/building.png" alt="Building workspace with isotherms every 0.5 °C over a warm rectangular object"></td>
</tr>
<tr>
<td valign="top"><b>Presentation</b><br>The biggest picture, with the least around it</td>
<td valign="top"><b>Building</b><br>Isotherms, thermal bridges, mould risk and heat-loss estimates for walls</td>
</tr>
</table>

### Make the picture clearer

<img src="docs/images/palettes.png" alt="The six palettes: Ironbow, White Hot, Black Hot, Rainbow, Hot and Inferno">

- Six palettes, with an automatic or locked temperature scale
- Rotation in 90° steps, with measurements that turn with the picture
- Optional on-device [2× AI upscaling](docs/upscaling.md). Measurement
  resolution stays at 256×192
- RGB contours and thermal overlay from an ordinary camera
  ([beta](docs/using.md#aligning-an-ordinary-camera-with-thermal-video-beta))

### Save it or share it live

| | |
|---|---|
| **Photo** | PNG, with an optional temperature matrix in CSV |
| **Video** | H.264, with measurements and on-image plots included |
| **Time-lapse** | Stills at a set interval |
| **Log** | Your measurements over time, in CSV |
| **Virtual camera** | Live thermal video in Teams, Zoom, Meet and FaceTime |

Show a client the hot connector you just found without exporting anything
first. Also a reliable way to derail a standup.

## Get started


**You need** macOS 14 or later and a **T2S+** with USB ID `1514:0001` or
`04b4:0100` (listed as `T2S+_R` on macOS).

1. [Download the latest DMG](https://github.com/dzaczek/t2s-thermal-macos/releases/latest)
   and drag **T2SCamera** into **Applications**.
2. Connect the camera, open the app and allow camera access.
3. Hold the camera still while the automatic shutter correction (NUC)
   finishes. Press **⌘R** to repeat it.
4. Click for a spot or drag for an area. Press **⌘S** to save a photo.

Releases are signed and notarised. You do not need Xcode, Python or Homebrew.

<details>
<summary><b>Set up the virtual camera (optional)</b></summary>

<br>

1. Keep the app in `/Applications`. macOS will not load the extension from
   anywhere else.
2. Choose **Install / Manage Camera Extension…** from the app menu and click
   **Activate**.
3. Approve it under **System Settings ▸ General ▸ Login Items & Extensions ▸
   Camera Extensions**.
4. Pick **T2S+ Thermal Camera** in your video app.

</details>

## Calibrate before you trust a number

After warm-up, aim the centre crosshair at a large, uniform, matte surface
whose temperature you have measured independently, then press **⌘K**.

> [!TIP]
> A forehead is not a 36 °C reference, and a shiny pot does not read like the
> water inside it. Without a known reference, treat readings as indicative.

Calibration belongs to one camera and one range, so do not copy it between
units. The [calibration guide](docs/using.md#calibrating-the-native-app) covers
two-point calibration and the experimental
[Empirical engine](docs/using.md#choosing-the-temperature-engine), whose
accuracy on hardware remains unverified.

## Documentation

| Guide | What is inside |
|---|---|
| [Start here](docs/README.md) | Installation, shortcuts, file formats, privacy, troubleshooting |
| [Using the app](docs/using.md) | Every tool and setting |
| [Po polsku](docs/start-pl.md) | Instrukcja i [karta pomiarów](docs/testy-t2s.pdf) |
| [How it works](docs/how-it-works.md) | Radiometry, USB control and the virtual camera |
| [Test results and limits](docs/algorithm-validation.md) | What has been verified, and what has not |
| [Python prototype](docs/python-prototype.md) | The reference the Swift port is checked against |

## Build from source

You need Xcode, an Apple Developer account and XcodeGen.

```bash
brew install xcodegen
./build.sh --run
```

The script finds Xcode and your signing team on its own.
See [building and releasing](docs/building.md) for signing and notarisation.

## Credits and licence

[Vitalii Tkachenko (@vitalaw)](https://github.com/vitalaw) contributed
[T2S+_R support, Hi Preview and high-range noise reduction](https://github.com/vitalaw/t2s-thermal-macos/pull/1).

The temperature model is a port of
[IR-Py-Thermal](https://github.com/diminDDL/IR-Py-Thermal) by diminDDL, who
reverse-engineered it for this camera family. Without that work this project
would not exist. USB control in the prototype uses
[uvc-util](https://github.com/jtfrey/uvc-util) (MIT).

Released under [GPLv3](LICENSE). See also the
[third-party notices](camera_extension/T2SCameraApp/Resources/ThirdPartyNotices.txt).
