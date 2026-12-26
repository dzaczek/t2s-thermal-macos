package pl.t2s;

import static java.lang.Math.*;
import static pl.t2s.Thermal.*;

import android.content.Context;
import android.graphics.*;
import android.view.*;
import java.util.*;

final class Scope extends View {
  static final String[] names = {"Żelazo", "Lawa", "Arktyka", "Biel", "Negatyw", "Spektrum"};
  static final int[][] colors = {
    {0x090921, 0x391266, 0x96185a, 0xe34230, 0xff9827, 0xffed91, 0xffffff},
    {0x100706, 0x64122b, 0xff3527, 0xffac20, 0xfffee4},
    {0x041125, 0x14328b, 0x008ec2, 0x38efd3, 0xffffff},
    {0, 0xffffff},
    {0xffffff, 0},
    {0x24064e, 0x165bdc, 0x00dfbc, 0xffef32, 0xfb301e}
  };
  final Bitmap bitmap = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888);
  final int[] pixels = new int[N], lut = new int[256];
  final Paint pen = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
  float[] frame;
  int x = 128, y = 96, u = 128, v = 96, mode = 0;
  boolean locked, markers = true;
  float low, high;
  Stats all, selection;
  Runnable change;
  final Rect imageBounds = new Rect(0, 0, W, H);

  Scope(Context c) {
    super(c);
    palette(0);
    setContentDescription("Termogram. Dotknij lub przeciągnij, aby mierzyć.");
  }

  void palette(int p) {
    int[] stops = colors[p];
    for (int i = 0; i < 256; i++) {
      float a = i * (stops.length - 1) / 255f;
      int k = min(stops.length - 2, (int) a);
      lut[i] =
          (int)
              new android.animation.ArgbEvaluator()
                  .evaluate(a - k, stops[k] | 0xff000000, stops[k + 1] | 0xff000000);
    }
    if (frame != null) update(frame);
  }

  void update(float[] values) {
    frame = values;
    all = stats(frame, 0, 0, 255, 191, false);
    if (!locked) {
      low = frame[all.cold()];
      high = frame[all.hot()];
    }
    for (int i = 0; i < N; i++)
      pixels[i] = lut[max(0, min(255, round((frame[i] - low) * 255 / max(.001f, high - low))))];
    bitmap.setPixels(pixels, 0, W, 0, 0, W, H);
    measureSelection();
  }

  void measureSelection() {
    selection = stats(frame, x, y, u, v, mode == 2);
    invalidate();
    change.run();
  }

  protected void onMeasure(int w, int h) {
    int width = MeasureSpec.getSize(w);
    setMeasuredDimension(width, width * 3 / 4);
  }

  @Override
  public boolean performClick() {
    super.performClick();
    if (frame != null) announceForAccessibility(Float.toString(selection.mean()));
    return true;
  }

  public boolean onTouchEvent(MotionEvent e) {
    if (frame == null) return false;
    if (e.getAction() == MotionEvent.ACTION_UP) performClick();
    int k = index((int) (e.getX() * W / getWidth()), (int) (e.getY() * H / getHeight()));
    if (e.getAction() == 0) getParent().requestDisallowInterceptTouchEvent(true);
    u = k % W;
    v = k / W;
    if (mode == 0 || e.getAction() == 0) {
      x = u;
      y = v;
    }
    measureSelection();
    return true;
  }

  void dot(Canvas c, int i, int color) {
    pen.setColor(color);
    c.drawCircle(i % W + .5f, i / W + .5f, 3, pen);
  }

  protected void onDraw(Canvas c) {
    if (frame == null) return;
    c.scale(getWidth() / 256f, getHeight() / 192f);
    pen.setStyle(Paint.Style.FILL);
    c.drawBitmap(bitmap, null, imageBounds, pen);
    pen.setStyle(Paint.Style.STROKE);
    for (int i = 0; i < 2; i++) {
      pen.setStrokeWidth(i == 0 ? 2.6f : 1.15f);
      pen.setColor(i == 0 ? 0xaa000000 : Color.WHITE);
      if (mode == 1)
        c.drawRect(min(x, u) + .5f, min(y, v) + .5f, max(x, u) + .5f, max(y, v) + .5f, pen);
      if (mode == 2) c.drawLine(x + .5f, y + .5f, u + .5f, v + .5f, pen);
      c.drawCircle(u + .5f, v + .5f, 5, pen);
      if (markers) {
        dot(c, all.cold(), i == 0 ? Color.BLACK : 0xff68eaff);
        dot(c, all.hot(), i == 0 ? Color.BLACK : 0xffff6743);
      }
    }
    pen.setStrokeWidth(1);
    for (int i = 0; i < 256; i++) {
      pen.setColor(lut[i]);
      c.drawLine(i, 189, i, 192, pen);
    }
  }

  static float[] demo(double t) {
    float[] f = new float[N];
    double cx = 135 + 18 * sin(t * .4);
    for (int i = 0; i < N; i++) {
      int x = i % W, y = i / W;
      double d = (x - cx) * (x - cx) + (y - 87) * (y - 87);
      double q = 21 + 3 * sin(x * .02) + 2 * cos(y * .05) + .3 * sin(i * 38);
      if (x > 23 && x < 233 && y > 16 && y < 174) {
        q += 4;
        if ((x % 14 < 3 || y % 17 < 2)) q += 1;
        if (abs(x - 131) < 49 && abs(y - 90) < 41 && (x % 6 < 3 || y % 6 < 3)) q += 7;
        if (abs(x - 131) < 40 && abs(y - 90) < 33) q += 10;
        if (abs(x - 56) < 12 && y % 38 < 24) q += 13;
        if (x > 198 && x < 219 && y % 24 < 14) q += 8;
      }
      f[i] = (float) (q + (31 + 7 * sin(t)) * exp(-d / 1150));
    }
    return f;
  }
}
