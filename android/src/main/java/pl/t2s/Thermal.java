package pl.t2s;

import static java.lang.Math.*;

import java.nio.*;

// Normal range model from ThermalDecoder.swift / IR-Py-Thermal (GPLv3).
final class Thermal {
  static final int W = 256, H = 192, N = W * H, BYTES = W * 196 * 2;
  Nuc nuc = new Nuc();
  boolean calibrated;
  boolean rejected;
  double[] signal = new double[N], temp = new double[N];

  private void smooth(double[] values, double[] output, int stride) {
    for (int i = 0; i < N; i++) {
      int pos = stride == 1 ? i % W : i / W, end = stride == 1 ? W : H;
      if (pos < 2 || pos >= end - 2) {
        output[i] = values[i];
        continue;
      }
      output[i] =
          (values[i - 2 * stride]
                  + 4 * values[i - stride]
                  + 6 * values[i]
                  + 4 * values[i + stride]
                  + values[i + 2 * stride])
              / 16;
    }
  }

  private double offset;

  private static double fourth(double x) {
    return x * x * x * x;
  }

  float[] decode(byte[] data, double emissivity, Double reference, long now, Runnable close) {
    rejected = false;
    if (data.length != BYTES || !(emissivity >= .1 && emissivity <= 1)) return null;
    ByteBuffer b = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
    short[] raw = new short[N];
    b.asShortBuffer().get(raw);
    int lo = 16384, hi = 0;
    for (short v : raw) {
      if (v < 0 || v >= 16384) return null;
      lo = min(lo, v);
      hi = max(hi, v);
    }
    if (hi == lo) return null;
    int m = N * 2;
    double fpa = 20 - (Short.toUnsignedInt(b.getShort(m + 2)) - 8617) / 37.682;
    int p = m + 512;
    double a = b.getFloat(p + 6), vertex = -.5 * b.getFloat(p + 10) / a;
    double slope = ((b.getFloat(p + 14) * fpa + b.getFloat(p + 18)) * fpa + b.getFloat(p + 22)) / a;
    if (!Double.isFinite(vertex) || !Double.isFinite(slope) || slope == 0 || fpa < -40 || fpa > 100)
      return null;
    nuc.observe(raw, now, fpa, close);
    if (nuc.running) return null;
    float[] out = new float[N];
    if (nuc.flat == null) {
      for (int i = 0; i < N; i++) out[i] = raw[i];
      return out;
    }
    // Work relative to the shutter pedestal (cal00 - 170).
    for (int i = 0; i < N; i++) signal[i] = raw[i] - nuc.flat[i];
    nuc.repair(signal);
    smooth(signal, temp, 1);
    smooth(temp, signal, W);
    // Fixed ambient and reflected 20 C, RH 50%, distance 1 m.
    double water = sqrt(.5 * exp(1.5587 + 20 * (.06939 + 20 * (-2.7816e-4 + 20 * 6.8455e-7))));
    double transmission =
        emissivity * (1.9 * exp(.002276 * water - .006569) - .9 * exp(.00667 * water - .01262));
    double bg = (1 - transmission) * fourth(293.15);
    double candidate = offset;
    if (reference != null) {
      // Solve the factory quadratic at the centre, preserving spatial contrast.
      double center = 0;
      for (int y = 92; y < 100; y++)
        for (int x = 124; x < 132; x++) center += signal[y * W + x] / 64;
      double apparent =
          sqrt(sqrt(bg + transmission * fourth(293.15 + (reference - 20) / .99725))) - 273.15;
      double radicand = (apparent - vertex) * (apparent - vertex) - center * slope;
      if (!(reference >= -20 && reference <= 120 && radicand >= 0 && apparent >= vertex)
          || nuc.level > 0) {
        rejected = true;
      } else candidate = vertex + sqrt(radicand) - fpa;
    }
    boolean estimate = calibrated || (reference != null && !rejected);
    double delta = fpa + candidate - vertex;
    for (int i = 0; i < N; i++) {
      if (!estimate) {
        out[i] = (float) signal[i];
        continue;
      }
      double k = 273.15 + vertex + sqrt(abs(delta * delta + signal[i] * slope));
      double t = sqrt(sqrt((fourth(k) - bg) / transmission)) - 273.15;
      t -= .00275 * (t - 20);
      if (!(t >= -20 && t <= 120)) {
        if (reference == null) return null;
        rejected = true;
        for (int j = 0; j < N; j++) out[j] = (float) signal[j];
        calibrated = false;
        return out;
      }
      out[i] = (float) t;
    }
    offset = candidate;
    calibrated = estimate;
    return out;
  }

  static int index(int x, int y) {
    return min(H - 1, max(0, y)) * W + min(W - 1, max(0, x));
  }

  record Stats(int cold, int hot, float mean) {}

  static Stats stats(float[] f, int x, int y, int u, int v, boolean line) {
    int low = index(x, y), high = low, n = 0;
    double sum = 0;
    int dx = abs(u - x), dy = abs(v - y), steps = max(dx, dy);
    for (int j = 0; j <= (line ? 0 : dy); j++) {
      for (int i = 0; i <= (line ? steps : dx); i++) {
        float s = i / (float) max(1, steps);
        int k =
            line
                ? index(round(x + s * (u - x)), round(y + s * (v - y)))
                : index(min(x, u) + i, min(y, v) + j);
        if (f[k] < f[low]) low = k;
        if (f[k] > f[high]) high = k;
        sum += f[k];
        n++;
      }
    }
    return new Stats(low, high, (float) (sum / n));
  }
}
