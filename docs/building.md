# Building and releasing

[← README](../README.md)

## Build from source

Requires Xcode, [xcodegen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`) and an Apple Developer account for signing — a system
extension cannot be loaded unsigned.

```bash
./build.sh            # build, sign, install to /Applications
./build.sh --run      # ... and launch
```

Run it from the repository root, where you land after a clone. The script that
does the work is `camera_extension/build.sh`, next to the Xcode project it
generates; the one at the root forwards to it, so either works and both take
the same arguments.

`build.sh` finds Xcode via `xcode-select -p` and the signing team from your
keychain, so there is nothing to edit. If either guess is wrong, copy
`camera_extension/build.config.example` to `camera_extension/build.config` and
set `T2S_DEVELOPER_DIR` / `T2S_TEAM_ID`; that file is git-ignored.

Nothing in the source hard-codes a team identifier: the entitlements use
Xcode's `$(TeamIdentifierPrefix)`, and the App Group name is read back at
runtime from the build's own code signature (`Shared/AppIdentity.swift`).

## Test a clean checkout

Use a macOS desktop session with full Xcode, XcodeGen, ripgrep and Python
3.12. The test runners compile Swift directly. They do not install the app
or open a camera. The UI suite creates temporary windows and compiles the
three bundled Core ML models.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
brew install xcodegen ripgrep python@3.12
python3.12 -m venv venv
venv/bin/python -m pip install -r requirements.txt
bash camera_extension/Tests/run.sh
bash camera_extension/Tests/workspace.sh
```

The first suite generates synthetic frames, compares Standard against
Python, tests Empirical separately and replays saved test snapshots. The
second covers native controls, measurement geometry, RGB alignment, masked
pixels, CSV, building analysis, model inference and rendering. See the
[validation notes](algorithm-validation.md). For changes to radiometry,
also record independent references on hardware. For RGB changes, repeat
the plane check with points excluded from the fit.

## Releasing a signed, notarised build

Use a clean checkout with the intended source, model packages and licence
files. **The release script replaces `camera_extension/dist`.** Save previous
packages elsewhere before running it. The regular install command replaces
`/Applications/T2SCamera.app` and stops running instances. Finish recordings
before installing.

1. Update `Version.xcconfig` and the changelog. Run both suites. Check the
   working tree for personal captures, profiles and signing files.
2. Select a team with a Developer ID Application identity and provisioning
   for the system extension. See [build.config.example](../camera_extension/build.config.example)
   for local overrides. If export needs access, sign into Xcode or configure
   the optional App Store Connect key outside version control.
3. Store notarisation credentials interactively and set `T2S_NOTARY_PROFILE=T2SCamera`
   in the ignored `camera_extension/build.config`.

```bash
xcrun notarytool store-credentials T2SCamera
./build.sh --release
```

4. Check both Apple submissions for `Accepted`. Verify the DMG, mount it,
   repeat signature and ticket validation on the enclosed app, and inspect
   the app and extension versions and architectures. Confirm the disk image
   contains just the app and the Applications link.

```bash
cd camera_extension/dist
image=$(ls T2SCamera-*.dmg)
codesign --verify --strict "$image"
xcrun stapler validate "$image"
spctl --assess --type open --context context:primary-signature -v "$image"
shasum -a 256 "$image" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
```

5. Tag the tested commit as `v<version>`. Publish the DMG and `SHA256SUMS.txt`
   together with the corresponding source, known limitations, upgrade notes
   and a link to the tagged guide. Download the published DMG and compare
   its SHA-256. Keep local exports, build logs, API keys and provisioning
   files out of the release attachments.

### Version and build number

`camera_extension/Version.xcconfig` defines the release version and
minimum build number for both the app and extension. `build.sh` chooses a
number above both the local counter and the app installed in `/Applications`.
It writes `build_number.txt` and `LocalBuild.xcconfig` (both git-ignored).
Xcode reads that same configuration, including the local signing team, so its
build does not revert to version 1.2 or build 1. Both numbers appear in About.

### Working in Xcode

From the repository root:

```bash
./build.sh --prepare
open camera_extension/T2SCamera.xcodeproj
```

Select the **T2SCameraApp** scheme; Run uses Release for thermal processing
performance. `--prepare` reserves the next build number and regenerates the
project without installing. Repeated builds inside Xcode keep that number.
Edit `Version.xcconfig` to change the release version; `project.yml` owns the
project structure, so manual edits to the generated project can be overwritten.

To build, install and launch the next build in `/Applications`, run
`./build.sh --run`. Xcode's Run launches its build copy; it does not replace
the installed app. Camera extension activation must use the installed copy.

### Performance

Build **Release**, not Debug. Swift without optimisation is not slightly slower
here, it is catastrophic: the 5x5 blur alone went from 100ms to 1ms, and the
whole frame from 151ms (~6fps) to 8.7ms. `build.sh` already uses Release.

**The camera is the ceiling.** It advertises exactly one mode -- 256x196 at a
fixed 25fps -- so 25fps is all the real thermal data there is. Measured
end to end, the app is already there: frames arrive at 25.4/s and 25.4/s are
processed (nothing dropped), using ~12ms of the 40ms budget, and the virtual
camera outputs a steady 25fps.

Run with `T2S_PROFILE=1` to print that breakdown every 5 seconds. Use it rather
than timing from outside -- polling the published frame file's mtime from a
shell undercounts badly, and reported 20fps for a pipeline actually running at
a full 25.

Never launch it with `sudo`: root does not hold the camera TCC permission and
sees a different, scrambled AVFoundation device list.

### App icon

The icon is generated, not a checked-in binary, so it stays editable and reuses
the Ironbow stops from `Palettes.swift` -- the icon and the live image are the
same colour ramp. To change it, edit `make_icon.swift` and re-run:

```bash
cd camera_extension
swift make_icon.swift T2SCameraApp/Assets.xcassets/AppIcon.appiconset
./build.sh
```

Each size is drawn natively rather than downscaled from one large canvas; the
viewfinder brackets are thin enough that scaling 1024 -> 16 destroys them. The
scan lines and drop shadow are skipped below 128px and the crosshair below
32px, for the same reason.

If a stale icon persists in the Dock or Finder, it is the LaunchServices icon
cache, not the build -- `build.sh` already re-registers the app, but the Dock
can need a restart.
