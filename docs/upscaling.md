# 2× upscaling and image quality

[Documentation](README.md) · [Picture controls](using.md#clearer-picture) · [Notices](../camera_extension/T2SCameraApp/Resources/ThirdPartyNotices.txt)

Select **View → AI Upscale ×2**. Leave it off when evaluating a small
feature against the original image. Try **SPAN** for low latency or
**RLFN** for live inspection. **SwinIR-light** runs only on Save Photo.
No model downloads are required by the app.

## What changes

The input is the displayed 256×192 grey grid. The model produces a
512×384 grey picture before palette mapping. Portrait images are rotated
into sensor orientation for inference and back afterwards. Core ML runs
locally with CPU and GPU enabled. Loading and warm-up run asynchronously.

The renderer shifts each predicted 2×2 block towards its source pixel's
mean. When the required shift exceeds eight grey levels it repeats the
source value instead. Output is rounded and clipped. A model failure
switches upscaling off. Partial Empirical frames bypass the models.
Measurements, alarms and the temperature matrix always use the source
grid. A sharp-looking edge can be an inference artefact.

## Benchmark on one T2S+ V2 scene

An Apple M2 Max replayed the same captured frames through the 1.6.2 native
processing and rendering code. All 125 post-NUC frames decoded. The table
reports warm timings after three unmeasured iterations. Total includes
preparation and rendering, excluding camera wait, virtual-camera publishing,
recording and window presentation.

| Mode | Frames timed | Median AI, ms | Median total, ms | 95th percentile total, ms | Over 40 ms |
|---|---:|---:|---:|---:|---:|
| Off | 110 | — | 5.79 | 6.09 | 0 |
| SPAN | 110 | 6.08 | 13.78 | 14.10 | 0 |
| RLFN | 110 | 8.72 | 16.44 | 16.73 | 0 |
| SwinIR-light | 24 | 114.95 | 123.05 | 123.39 | 24 |

At 25 fps the interval is 40 ms. Both live models fit that interval in
this test. Different GPUs, scenes and additional overlays can change it.

For the quality check, 20 frames shared a fixed grey scale. We averaged
2×2 pixels to 128×96, mirrored the reduced image to fill the model input
and compared the reconstructed crop to the original. Edge samples were
selected at or above the 95th percentile of squared gradient magnitude.
Smaller root mean square error (RMSE) indicates a closer match.

| Method | RMSE in grey levels | Edge RMSE |
|---|---:|---:|
| Bicubic | 0.529 | 1.160 |
| SPAN | 0.484 | 0.610 |
| RLFN | 0.481 | 0.601 |
| SwinIR-light | 0.484 | 0.601 |

RLFN and SwinIR-light tied on edges. The small differences between
networks may change on another scene. This experiment provides no
512×384 ground truth, no evidence of subpixel defect detection and no
temperature accuracy specification. The original camera frames were
processed in memory. No private scene is bundled.

## Developer tools

The app builds from the checked-in `.mlpackage` files. To run the optional
Python comparison or regenerate models, set up an isolated environment.

```bash
cd tools/superres
python3.12 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python compare.py /path/to/standard-snapshot.json
.venv/bin/python compare.py --still /path/to/still-1.csv /path/to/still-2.csv
```

Use complete Standard snapshots with shutter references or numeric matrix
CSVs. Keep the camera still for temporal comparisons. The script writes
comparison sheets to `out/` and reports reconstruction and detail variation
in °C-equivalent image units. Its floating-point pipeline differs from the
native 8-bit benchmark. Compare methods within a run.

[convert.py](../tools/superres/convert.py) downloads pinned upstream
sources and checkpoints, checks SHA-256, wraps RGB models for grey input
and output and compares Core ML to PyTorch. Running it writes model packages.
Use a separate checkout and review the resulting binary changes.

```bash
.venv/bin/python convert.py span rlfn swinir
cd ../..
bash camera_extension/Tests/workspace.sh
```

Conversion checks mean and maximum disagreement on a generated probe.
The workspace suite checks orientation, block means, thresholds, model
loading, the photo-only restriction and the fallback when a model is missing.
