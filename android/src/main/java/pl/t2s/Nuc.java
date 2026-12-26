package pl.t2s;

import static java.lang.Math.*;
import static pl.t2s.Thermal.*;

import java.util.*;

// Calibration.swift ShutterSequence. Time values are monotonic milliseconds.
final class Nuc {
  private short[] open, previous;
  private final List<short[]> samples = new ArrayList<>();
  private int stable, returning;
  private long start;
  private volatile long released = -1;
  volatile boolean running = true;
  double[] flat;
  private final BitSet defects = new BitSet(N);
  private double base;
  int level;
  double drift;

  static double change(short[] a, short[] b) {
    double sum = 0, squares = 0;
    for (int y = 0; y < H; y += 16)
      for (int x = 0; x < W; x += 16) {
        int delta = 0;
        for (int j = y; j < y + 16; j++)
          for (int i = j * W + x; i < j * W + x + 16; i++) delta += a[i] - b[i];
        double mean = delta / 256.;
        sum += mean;
        squares += mean * mean;
      }
    double n = N / 256.;
    return sqrt(max(0, squares / n - (sum / n) * (sum / n)));
  }

  void observe(short[] frame, long now, double fpa, Runnable close) {
    if (!running) {
      if (flat != null) {
        drift = fpa - base;
        level =
            abs(drift) >= (level == 2 ? 1.8 : 2) ? 2 : abs(drift) >= (level > 0 ? .8 : 1) ? 1 : 0;
      }
      return;
    }
    if (open == null) {
      open = frame;
      start = now;
      close.run();
      return;
    }
    if (now - start < 600) return;
    if (released >= 0) {
      if (now - released >= 10000) {
        running = false;
        return;
      }
      returning = change(frame, samples.get(samples.size() - 1)) >= 4 ? returning + 1 : 0;
      if (returning >= 3) {
        build();
        base = fpa;
        running = false;
      }
      return;
    }
    if (previous != null) {
      if (change(previous, frame) < 4 && change(open, frame) >= 4) {
        if (++stable >= 3) samples.add(frame);
      } else {
        stable = 0;
        samples.clear();
      }
    }
    previous = frame;
    if (samples.size() == 15 || now - start >= 10000) {
      if (samples.size() < 5) running = false;
      else released = now;
    }
  }

  boolean hold() {
    return running && released < 0;
  }

  private void build() {
    flat = new double[N];
    for (short[] s : samples) for (int i = 0; i < N; i++) flat[i] += s[i];
    double lo = 16384, hi = 0;
    for (int i = 0; i < N; i++) {
      flat[i] /= samples.size();
      lo = min(lo, flat[i]);
      hi = max(hi, flat[i]);
    }
    for (int i = 0; i < N; i++) if (flat[i] < lo + .05 * (hi - lo)) defects.set(i);
    if (defects.cardinality() > 50) defects.clear();
    samples.clear();
    open = previous = null;
  }

  void repair(double[] signal) {
    for (int i = defects.nextSetBit(0); i >= 0; i = defects.nextSetBit(i + 1)) {
      double sum = 0;
      int n = 0;
      for (int y = max(0, i / W - 1); y <= min(H - 1, i / W + 1); y++)
        for (int x = max(0, i % W - 1); x <= min(W - 1, i % W + 1); x++) {
          int k = y * W + x;
          if (!defects.get(k)) {
            sum += signal[k];
            n++;
          }
        }
      if (n > 0) signal[i] = sum / n;
    }
  }
}
