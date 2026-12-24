"""Recompute the Mac app's centre reading offline using the Python decoder."""
import argparse
import json
from pathlib import Path
import sys

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from irpythermal import Camera

N = 256 * 192


def centre(counts, rotation):
    image = np.rot90(counts.reshape(192, 256), -rotation)
    y, x = np.array(image.shape) // 2
    kernel = np.array([1, 4, 6, 4, 1]) / 16
    return kernel @ image[y-2:y+3, x-2:x+3] @ kernel


def load(path):
    frame = json.loads(path.read_text())
    if frame.get('empiricalPoints'):
        raise ValueError('Empirical snapshot uses signed shutter differences, not the Python model')
    raw = np.asarray(frame['raw'], dtype='<u2')
    if raw.shape != (N + 1024,):
        raise ValueError('Expected one 256x196 frame')
    return frame, raw


def corrected_counts(frame, raw):
    """Shutter-corrected counts before smoothing, with dead pixels repaired."""
    ref = np.asarray(frame['reference'], dtype=float)
    if ref.shape != (N,) or not np.isfinite(ref).all():
        raise ValueError('Invalid reference')
    anchor = ref.mean() if frame['high'] else float(raw[N+256]) - 170
    corrected = raw[:N] - ref + anchor
    dead = ref < ref.min() + np.ptp(ref) * .05
    if 0 < dead.sum() <= 50:
        valid = np.where(dead, np.nan, corrected).reshape(192, 256)
        for i in np.flatnonzero(dead):
            y, x = divmod(i, 256)
            patch = valid[max(0, y-1):y+2, max(0, x-1):x+2]
            if np.isfinite(patch).any():
                corrected[i] = np.nanmean(patch)
    return np.floor(corrected.clip(0, 16383) + .5), ref, anchor


def temperature_table(frame, raw):
    """Celsius for every count, plus what the camera model used to get there."""
    camera = Camera.__new__(Camera)
    camera.width, camera.height = 256, 192
    camera.init_parameters()
    camera.fourLinePara, camera.userArea = N, 383
    camera.camera_raw = True
    # Ignore non-radiometric serial/firmware and min/max annotations.
    raw = raw.copy()
    raw[N+280:N+291] = 0
    raw[N+2:N+13] = 0
    camera.frame_raw_u16 = raw
    camera.userOffset = 0
    camera.range = 450 if frame['high'] else 120
    camera.correction_coefficient_m = frame['scale']
    camera.correction_coefficient_b = frame['bias']
    with np.errstate(invalid='ignore'):
        info, _ = camera.info()
        shutter = frame['shutterOffset'] + (0 if frame['high'] else info['temp_fpa'])
        camera.offset_temp_shutter = shutter - info['temp_shutter']
        _, table = camera.info()
    return table, info, shutter


def replay(path):
    frame, raw = load(path)
    print(path.name, frame['timestamp'], 'high' if frame['high'] else 'normal')
    print('FPA raw, cal00:', raw[N+1], raw[N+256])
    print('correction, reflected, air, humidity, emissivity, distance:',
          *raw[N+383:N+393].view('<f4'), raw[N+393])
    if not frame.get('reference'):
        print('Missing shutter reference. Repeat NUC.')
        return False

    counts, ref, anchor = corrected_counts(frame, raw)
    count = centre(counts, frame['rotation'])
    print(f'Reference mean {ref.mean():.2f}, anchor {anchor:.2f}, centre {count:.4f}')
    table, info, shutter = temperature_table(frame, raw)
    temp = float(table[int(count + .5)])
    print(f"FPA {info['temp_fpa']:.3f} C, model shutter {shutter:.3f} C, replay {temp:.4f} C")
    if 'centreC' not in frame:
        print('No accepted reading in snapshot.')
        return False
    error = temp - frame['centreC']
    print(f"App {frame['centreC']:.4f} C, replay minus app {error:+.5f} C")
    return abs(count - frame['centreCount']) < 1e-6 and abs(error) < .01


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshots', nargs='+', type=Path)
    files = parser.parse_args().snapshots
    results = []
    for path in files:
        try:
            results.append(replay(path))
        except (ValueError, KeyError, TypeError, ArithmeticError, IndexError, OSError) as exc:
            print(path, exc, file=sys.stderr)
            results.append(False)
    sys.exit(0 if all(results) else 1)
