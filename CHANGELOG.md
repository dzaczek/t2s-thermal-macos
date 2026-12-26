# Release history

## 1.6.3 · 2026-12-26 · build 78

- Added T2S+_R support, Hi Preview and high-range image improvements from
  [Vitalii Tkachenko (@vitalaw)](https://github.com/vitalaw/t2s-thermal-macos/pull/1). Vitalii also confirmed that build 78 works on his T2S+_R.
- Kept video, photos, time-lapse, RGB overlays, upscaling and virtual output
  available in Hi Preview. Temperature logging pauses until readings return.
- Separated calibration by USB model, serial number when available, and range.
  Connect your previously calibrated T2S+ first to inherit existing settings.

## 1.6.2 · 2026-12-24 · build 77

**Upgrade action.** Repeat Standard calibration in the normal range after
warm-up. FPA tracking replaces the previous absolute normal-range shutter
estimate, so the app ignores older normal offsets and two-point fits.
High-range calibration remains separate.

### Measurements

- Standard checks the camera's reported settings, waits for the shutter to
  close and reopen, and indicates sensor drift at the NUC controls.
- The [Empirical engine](docs/using.md#choosing-the-temperature-engine)
  fits three anchors and tests two more. It supports a separate verification
  step, rejects unstable input and hatches unavailable pixels. Profiles
  expire on NUC, range changes or stopping IR.
- ΔT comparisons use an object or a saved baseline. Building mode adds
  thermal bridge, condensation and heat-loss estimates and isotherms.
- A raw radiometry snapshot preserves camera metadata, the shutter reference
  and settings. Standard snapshots can be replayed offline.

### Display and capture

- Optional SPAN and RLFN enlargement for live viewing, SwinIR-light for
  manually saved photos, temporal noise reduction, detail and auto contrast.
- RGB contour overlay and refinements to beta plane alignment.
- Rotated photos and time-lapse matrices keep the displayed dimensions.
  Unavailable empirical readings remain blank in CSV.

### Validation and limits

See [radiometry validation](docs/algorithm-validation.md) and
[image benchmarks](docs/upscaling.md). Absolute accuracy requires independent
measurements on the individual camera. AI detail is inferred. RGB alignment
remains beta.

[Compare with 1.6.1](https://github.com/dzaczek/t2s-thermal-macos/compare/v1.6.1...v1.6.2)
· [Earlier releases](https://github.com/dzaczek/t2s-thermal-macos/releases)
