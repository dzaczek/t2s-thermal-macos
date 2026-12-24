"""Compare the super-resolution networks with plain interpolation.

    .venv/bin/python compare.py snapshot.json ... [--still a.json b.json ...]

Takes radiometry snapshots (Camera > Save Radiometry Snapshot) or the app's
temperature CSVs. A snapshot is tried twice: straight from the sensor, and
after the app's 5x5 blur. A CSV is already blurred. Writes one picture per
frame to out/ and prints three checks:

  error     the frame is halved, enlarged again and compared with the original
  edges     the same, only where the original has strong gradients
  flicker   --still only: how much fine detail changes between frames of a
            scene that does not move. Above interpolation means the network is
            turning noise into detail.
"""
import argparse
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / 'camera_extension/Tests'))
import replay

NAMES = ['span', 'rlfn', 'swinir']


def blur(image):
    kernel = np.array([1, 4, 6, 4, 1]) / 16
    for axis in (0, 1):
        weight = np.apply_along_axis(np.convolve, axis, np.ones_like(image), kernel, 'same')
        image = np.apply_along_axis(np.convolve, axis, image, kernel, 'same') / weight
    return image


def frames(path):
    """Celsius images by stage, in sensor orientation."""
    if path.suffix == '.csv':
        image = np.loadtxt(path, delimiter=',')
        if image.shape == (256, 192):
            image = np.rot90(image)
        if image.shape != (192, 256):
            raise ValueError(f'expected 256x192, got {image.shape[::-1]}')
        return {'blurred': image}
    frame, raw = replay.load(path)
    if not frame.get('reference'):
        raise ValueError('no shutter reference, repeat NUC and save again')
    counts = replay.corrected_counts(frame, raw)[0].reshape(192, 256)
    table = replay.temperature_table(frame, raw)[0]
    stages = {name: table[np.floor(c + .5).astype(int)] for name, c in
              (('sensor', counts), ('blurred', blur(counts)))}
    if not all(np.isfinite(image).all() for image in stages.values()):
        raise ValueError('some counts have no valid temperature')
    return stages


def interpolate(image):
    size = (image.shape[1] * 2, image.shape[0] * 2)
    return np.asarray(Image.fromarray(image.astype(np.float32)).resize(size, Image.BICUBIC), dtype=float)


def halve(image):
    h, w = image.shape
    return image.reshape(h // 2, 2, w // 2, 2).mean((1, 3))


def keep_means(image, large):
    """Shift every 2x2 block so its mean is the original pixel again."""
    return large + (image - halve(large)).repeat(2, 0).repeat(2, 1)


def upscale(model, image):
    """Same steps as SuperResolution.swift."""
    lo, span = image.min(), max(np.ptp(image), 1e-6)
    grey = ((image - lo) / span).astype(np.float32)
    out = model.predict({'grey': grey[None, None]})['upscaled'][0, 0].astype(float)
    wrong = (abs(grey - halve(out)) * 255 > 8).repeat(2, 0).repeat(2, 1)
    out = np.where(wrong, grey.repeat(2, 0).repeat(2, 1), keep_means(grey, out))
    return out * span + lo


def enlarge_half(method, image):
    """The models only take full frames, so mirror a half-size one to fill it."""
    small = halve(image)
    h, w = small.shape
    return method(np.pad(small, ((0, h), (0, w)), 'symmetric'))[:2 * h, :2 * w]


def picture(results, path):
    lo, hi = next(iter(results.values()))[0].min(), next(iter(results.values()))[0].max()
    cell, columns = 512, len(next(iter(results.values()))) - 1
    sheet = Image.new('RGB', (cell * columns, (384 + 24) * 2 * len(results)))
    draw = ImageDraw.Draw(sheet)
    for row, (stage, images) in enumerate(results.items()):
        for column, (name, image) in enumerate(zip(['interpolation', 'interpolation + means'] + NAMES, images[1:])):
            grey = Image.fromarray((np.clip((image - lo) / max(hi - lo, 1e-6), 0, 1) * 255).astype(np.uint8))
            x, y = column * cell, row * 2 * 408
            draw.text((x + 6, y + 6), f'{name} / {stage}', fill='white')
            sheet.paste(grey, (x, y + 24))
            draw.text((x + 6, y + 414), 'centre, 4x', fill='white')
            sheet.paste(grey.crop((192, 144, 320, 240)).resize((512, 384), Image.NEAREST), (x, y + 432))
    sheet.save(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('files', nargs='*', type=Path)
    parser.add_argument('--still', nargs='+', type=Path, default=[])
    args = parser.parse_args()
    out = HERE / 'out'
    out.mkdir(exist_ok=True)
    # GPU as in the app: preparing SwinIR for the Neural Engine takes minutes.
    models = {n: ct.models.MLModel(str(ROOT / f'camera_extension/T2SCameraApp/Models/{n}.mlpackage'),
                                   compute_units=ct.ComputeUnit.CPU_AND_GPU) for n in NAMES}
    # The second row shows how much of a gain is only the block correction.
    methods = {'interpolation': interpolate,
               'interp + means': lambda image: keep_means(image, interpolate(image)),
               **{n: lambda image, m=m: upscale(m, image) for n, m in models.items()}}
    errors, edges, detail = {}, {}, {}
    for path in dict.fromkeys(args.files + args.still):
        try:
            stages = frames(path)
        except (ValueError, KeyError, OSError) as problem:
            print(f'skipped {path.name}: {problem}')
            continue
        results = {}
        for stage, image in stages.items():
            gradient = np.hypot(*np.gradient(image))
            strong = gradient >= np.quantile(gradient, .95)
            results[stage] = [image]
            for name, method in methods.items():
                large = method(image)
                results[stage].append(large)
                wrong = (enlarge_half(method, image) - image) ** 2
                errors.setdefault((stage, name), []).append(np.sqrt(wrong.mean()))
                edges.setdefault((stage, name), []).append(np.sqrt(wrong[strong].mean()))
                if path in args.still:
                    detail.setdefault((stage, name), []).append(large - interpolate(halve(large)))
        picture(results, out / f'{path.stem}.png')
    print(f"{'input':8} {'method':15} {'error C':>8} {'edges C':>8} {'flicker C':>10}")
    for key in errors:
        series = detail.get(key, [])
        flicker = f'{np.std(series, axis=0).mean():10.4f}' if len(series) > 1 else f"{'-':>10}"
        print(f'{key[0]:8} {key[1]:15} {np.mean(errors[key]):8.4f} {np.mean(edges[key]):8.4f} {flicker}')
    print(f'pictures in {out}')


if __name__ == '__main__':
    main()
