package pl.t2s;

import static java.lang.Math.*;
import static pl.t2s.Thermal.*;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.hardware.usb.*;
import android.os.*;
import android.provider.MediaStore;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;

public class Main extends Activity {
  static final int BG = 0xff0c1016,
      CARD = 0xff191f29,
      INK = 0xfff6f7fb,
      MUTED = 0xffa4afbf,
      ORANGE = 0xffff9151;
  final Handler ui = new Handler(Looper.getMainLooper());
  Scope scope;
  TextView status, reading, minLabel, maxLabel, freeze, pal, source, modeLabel, limits;
  View graph;
  final ArrayList<Float> history = new ArrayList<>();
  volatile Camera camera;
  boolean paused = false, demo = true, raw = false;
  volatile Double reference;
  volatile Nuc cycle;
  TextView nucButton;

  void beginNuc() {
    if (camera == null) return;
    stopMovie();
    reference = null;
    paused = false;
    freeze.setText("Pauza");
    history.clear();
    graph.invalidate();
    scope.frame = null;
    scope.invalidate();
    scope.locked = false;
    reading.setText("—");
    minLabel.setText("—");
    maxLabel.setText("—");
    limits.setText("");
    nucButton.setVisibility(View.VISIBLE);
    nucButton.setEnabled(false);
    nucButton.setTextColor(ORANGE);
    nucButton.setText("NUC w toku • trzymaj kamerę nieruchomo");
    status.setText("USB   /   Skieruj na scenę z kontrastem cieplnym");
    last = SystemClock.elapsedRealtime() + 12000;
    cycle = new Nuc();
  }

  volatile double emissivity = .95;
  double alarm = 65;
  long last, plot;
  int palette;
  String[] modes = {"Punkt", "Obszar", "Linia"};

  int dp(int v) {
    return round(v * getResources().getDisplayMetrics().density);
  }

  LinearLayout row(LinearLayout parent) {
    LinearLayout r = new LinearLayout(this);
    r.setGravity(Gravity.CENTER_VERTICAL);
    parent.addView(r, -1, -2);
    return r;
  }

  GradientDrawable bg(int color, int radius) {
    GradientDrawable b = new GradientDrawable();
    b.setColor(color);
    b.setCornerRadius(dp(radius));
    return b;
  }

  TextView label(LinearLayout parent, String text, int size, int color) {
    TextView v = new TextView(this);
    v.setText(text);
    v.setTextSize(size);
    v.setTextColor(color);
    v.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
    v.setPadding(dp(5), dp(6), dp(5), dp(6));
    parent.addView(v, new LinearLayout.LayoutParams(0, -2, 1));
    return v;
  }

  TextView button(LinearLayout r, String text, Runnable action) {
    TextView v = label(r, text, 14, INK);
    v.setGravity(Gravity.CENTER);
    v.setMinHeight(dp(50));
    v.setBackground(bg(CARD, 16));
    ((LinearLayout.LayoutParams) v.getLayoutParams()).setMargins(dp(3), dp(5), dp(3), dp(5));
    v.setOnClickListener(view -> action.run());
    return v;
  }

  void accent(TextView v) {
    v.setBackground(bg(ORANGE, 16));
    v.setTextColor(BG);
  }

  public void onCreate(Bundle b) {
    super.onCreate(b);
    SharedPreferences prefs = getPreferences(MODE_PRIVATE);
    palette = prefs.getInt("palette", 0);
    alarm = prefs.getFloat("alarm", 65);
    ScrollView scroll = new ScrollView(this);
    scroll.setBackgroundColor(BG);
    scroll.setOnApplyWindowInsetsListener(
        (v, i) -> {
          v.setPadding(
              i.getSystemWindowInsetLeft(),
              i.getSystemWindowInsetTop(),
              i.getSystemWindowInsetRight(),
              i.getSystemWindowInsetBottom());
          return i;
        });
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setPadding(dp(13), dp(8), dp(13), dp(24));
    scroll.addView(root);
    setContentView(scroll);
    LinearLayout r = row(root);
    label(r, "T2S+", 26, INK);
    label(r, "ALPHA  01", 11, ORANGE);
    source = button(r, "USB-C", this::connect);
    accent(source);
    status = label(row(root), "DEMO    /    Symulacja elektroniki", 13, MUTED);
    nucButton = button(row(root), "NUC", this::beginNuc);
    nucButton.setVisibility(View.GONE);
    scope = new Scope(this);
    scope.change = this::refresh;
    scope.palette(palette);
    scope.markers = prefs.getBoolean("markers", true);
    root.addView(scope, -1, -2);
    scope.setBackground(bg(CARD, 18));
    scope.setClipToOutline(true);
    limits = label(row(root), "", 12, MUTED);
    limits.setGravity(Gravity.CENTER);
    r = row(root);
    modeLabel =
        button(
            r,
            "Punkt  ▾",
            () ->
                menu(
                    "Pomiar",
                    modes,
                    i -> {
                      scope.mode = i;
                      scope.x = scope.u;
                      scope.y = scope.v;
                      modeLabel.setText(modes[i] + "  ▾");
                      history.clear();
                      if (scope.frame != null) scope.measureSelection();
                    }));
    pal = button(r, Scope.names[palette] + "  ▾", this::palettes);
    button(r, "Opcje  ▾", this::options);
    r = row(root);
    label(r, "ODCZYT", 11, MUTED);
    label(r, "MIN", 11, 0xff69dafa);
    label(r, "MAX", 11, ORANGE);
    r = row(root);
    reading = label(r, "—", 22, INK);
    minLabel = label(r, "—", 19, INK);
    maxLabel = label(r, "—", 19, INK);
    graph =
        new View(this) {
          final Paint p = new Paint(1);
          final Path path = new Path();

          protected void onDraw(Canvas c) {
            if (history.size() < 2) return;
            float lo = Collections.min(history), hi = Collections.max(history);
            path.reset();
            for (int i = 0; i < history.size(); i++) {
              float x = dp(10) + (getWidth() - dp(20)) * i / 119f,
                  y =
                      getHeight()
                          - dp(10)
                          - (getHeight() - dp(20)) * (history.get(i) - lo) / max(.1f, hi - lo);
              if (i == 0) path.moveTo(x, y);
              else path.lineTo(x, y);
            }
            p.setStyle(Paint.Style.STROKE);
            p.setColor(ORANGE);
            p.setStrokeWidth(dp(2));
            c.drawPath(path, p);
          }
        };
    graph.setBackground(bg(CARD, 14));
    root.addView(graph, -1, dp(68));
    label(row(root), "Trend odczytu   •   ostatnie 120 próbek", 12, MUTED);
    r = row(root);
    freeze =
        button(
            r,
            "Pauza",
            () -> {
              if (scope.frame != null) {
                stopMovie();
                paused = !paused;
                freeze.setText(paused ? "Wznów" : "Pauza");
              }
            });
    accent(
        button(
            r,
            "Zapisz",
            () -> menu("Eksport", new String[] {"Obraz PNG", "Macierz CSV"}, this::save)));
    button(
        r,
        "Źródło",
        () ->
            menu(
                "Źródło",
                new String[] {"Kamera USB-C", "Symulacja"},
                i -> {
                  if (i == 0) connect();
                  else reset(true, "DEMO    /    Symulacja elektroniki");
                }));
    record = button(row(root), "Nagraj MP4", this::toggleMovie);
    record.setTextColor(ORANGE);
  }

  Movie movie;
  TextView record;

  String unit() {
    return demo ? "DEMO_C" : raw ? "RAW" : "EST_C";
  }

  void toggleMovie() {
    if (movie != null) {
      stopMovie();
      return;
    }
    if (scope.frame == null || paused) {
      toast("Włącz podgląd");
      return;
    }
    try {
      movie = new Movie(getContentResolver(), unit());
      record.setText("●  Zatrzymaj nagrywanie");
      capture();
    } catch (Exception e) {
      stopMovie();
      toast("Błąd kodera H.264");
    }
  }

  void capture() {
    if (movie == null) return;
    try {
      movie.frame(scope, unit() + "    " + reading.getText() + "    " + limits.getText());
    } catch (RuntimeException e) {
      stopMovie();
    }
  }

  void stopMovie() {
    if (movie == null) return;
    Movie m = movie;
    movie = null;
    record.setText("Nagraj MP4");
    try {
      toast(m.finish() ? "MP4 w Pobranych" : "Nagranie zbyt krótkie");
    } catch (Exception e) {
      toast("Błąd zapisu MP4");
    }
  }

  void menu(String title, String[] choices, java.util.function.IntConsumer callback) {
    AlertDialog dialog =
        new AlertDialog.Builder(this)
            .setTitle(title)
            .setItems(choices, (d, i) -> callback.accept(i))
            .create();
    dialog.show();
    if (choices == Scope.names) {
      ListView list = dialog.getListView();
      list.setAdapter(
          new ArrayAdapter<String>(this, android.R.layout.simple_list_item_1, choices) {
            public View getView(int position, View old, ViewGroup parent) {
              TextView v = (TextView) super.getView(position, old, parent);
              int[] colors = Scope.colors[position].clone();
              for (int k = 0; k < colors.length; k++) colors[k] |= 0xff000000;
              GradientDrawable sample =
                  new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, colors);
              sample.setCornerRadius(dp(6));
              sample.setBounds(0, 0, dp(120), dp(20));
              v.setCompoundDrawables(null, null, sample, null);
              v.setTextColor(position == palette ? ORANGE : INK);
              return v;
            }
          });
      list.setOnItemClickListener(
          (parent, view, i, id) -> {
            dialog.dismiss();
            callback.accept(i);
          });
    }
    Window w = dialog.getWindow();
    w.setGravity(Gravity.BOTTOM);
    w.setBackgroundDrawable(bg(CARD, 24));
    w.setLayout(-1, -2);
  }

  void palettes() {
    menu(
        "Paleta",
        Scope.names,
        i -> {
          palette = i;
          scope.palette(i);
          pal.setText(Scope.names[i] + "  ▾");
        });
  }

  void options() {
    menu(
        "Ustawienia",
        new String[] {
          scope.locked ? "Automatyczna skala" : "Zablokuj skalę",
          scope.markers ? "Ukryj ekstrema" : "Pokaż ekstrema",
          "Alarm MAX • " + alarm + " °C",
          "Emisyjność • " + emissivity,
          "Kalibracja USB • znana temperatura"
        },
        i -> {
          if (i == 0 && scope.frame != null) {
            scope.locked = !scope.locked;
            scope.update(scope.frame);
          }
          if (i == 1) {
            scope.markers = !scope.markers;
            scope.invalidate();
          }
          if (i == 2)
            number(
                "Alarm wizualny °C",
                alarm,
                -20,
                120,
                v -> {
                  alarm = v;
                  refresh();
                });
          if (i >= 3) {
            if (camera == null || scope.frame == null || paused) {
              toast("Włącz podgląd USB na żywo");
              return;
            }
            if (i == 3)
              number(
                  "Emisyjność obiektu",
                  emissivity,
                  .1,
                  1,
                  v -> {
                    emissivity = v;
                    history.clear();
                  });
            else
              number(
                  "Po rozgrzaniu skieruj środek kadru na jednolitą powierzchnię. Podaj temperaturę"
                      + " (°C)",
                  22,
                  -20,
                  120,
                  v -> {
                    if (camera != null && nucButton.isEnabled() && cycle.flat != null)
                      reference = v;
                    else toast("Najpierw wykonaj NUC");
                  });
          }
        });
  }

  void number(
      String title, double initial, double lo, double hi, java.util.function.DoubleConsumer save) {
    EditText input = new EditText(this);
    input.setInputType(0x3002);
    input.setText("" + initial);
    input.selectAll();
    new AlertDialog.Builder(this)
        .setTitle(title)
        .setView(input)
        .setNegativeButton("Anuluj", null)
        .setPositiveButton(
            "Zastosuj",
            (d, i) -> {
              try {
                double v = Double.parseDouble(input.getText().toString().replace(',', '.'));
                if (v >= lo && v <= hi) {
                  save.accept(v);
                  return;
                }
              } catch (Exception ignored) {
              }
              toast("Zakres " + lo + " … " + hi);
            })
        .show();
  }

  String fmt(float n) {
    return raw ? "" + round(n) : String.format(Locale.getDefault(), "%.1f°", n);
  }

  void refresh() {
    if (scope.frame == null) return;
    Stats s = scope.mode == 0 ? scope.all : scope.selection;
    float max = scope.frame[s.hot()], value = scope.selection.mean();
    reading.setText(fmt(value));
    minLabel.setText(fmt(scope.frame[s.cold()]));
    maxLabel.setText(fmt(max));
    boolean warn = !raw && max >= alarm;
    maxLabel.setTextColor(warn ? 0xffff524b : INK);
    limits.setText(
        fmt(scope.low)
            + (scope.locked ? "   •   STAŁA   •   " : "   •   AUTO   •   ")
            + fmt(scope.high)
            + (warn ? "    ▲ ALARM" : ""));
    if (!paused && SystemClock.elapsedRealtime() - plot >= 200) {
      plot = SystemClock.elapsedRealtime();
      history.add(value);
      if (history.size() > 120) history.remove(0);
      graph.invalidate();
    }
  }

  void toast(String msg) {
    Toast.makeText(this, msg, Toast.LENGTH_LONG).show();
  }

  void reset(boolean simulation, String message) {
    stopMovie();
    nucButton.setVisibility(View.GONE);
    Camera old = camera;
    camera = null;
    if (old != null) old.close();
    paused = false;
    freeze.setText("Pauza");
    demo = simulation;
    raw = !demo;
    reference = null;
    history.clear();
    graph.invalidate();
    scope.frame = null;
    scope.locked = false;
    scope.invalidate();
    status.setText(message);
    reading.setText("—");
    minLabel.setText("—");
    maxLabel.setText("—");
    limits.setText("");
  }

  void connect() {
    UsbDevice device = Camera.find(this);
    if (device == null) {
      toast("Podłącz T2S+ przez USB OTG");
      return;
    }
    if (checkSelfPermission(android.Manifest.permission.CAMERA)
        != PackageManager.PERMISSION_GRANTED) {
      requestPermissions(new String[] {android.Manifest.permission.CAMERA}, 7);
      return;
    }
    reset(false, "USB    /    Oczekiwanie na RAW…");
    Thermal decoder = new Thermal();
    class Session {
      Camera active;

      void fail(String msg) {
        ui.post(
            () -> {
              if (camera == active) reset(false, msg);
            });
      }

      void accept(byte[] bytes) {
        if (active != camera) return;
        Nuc n = cycle;
        decoder.nuc = n;
        Double ref = reference;
        float[] f =
            decoder.decode(
                bytes, emissivity, ref, SystemClock.elapsedRealtime(), () -> active.shutter(n));
        if (f == null) {
          if (n.running)
            ui.post(
                () -> {
                  if (camera == active && cycle == n) last = SystemClock.elapsedRealtime();
                });
          return;
        }
        boolean counts = n.flat == null || !decoder.calibrated, rejected = decoder.rejected;
        int level = n.level;
        String note =
            n.flat == null
                ? "NUC nieudany • dotknij, by ponowić"
                : String.format(
                    Locale.getDefault(),
                    "Sensor %+.1f °C   •   %s",
                    n.drift,
                    level == 2
                        ? "Wykonaj NUC teraz"
                        : level == 1 ? "Zalecany NUC" : "NUC OK · powtórz");
        ui.post(
            () -> {
              if (active != camera || cycle != n) return;
              last = SystemClock.elapsedRealtime();
              nucButton.setEnabled(true);
              nucButton.setText(note);
              nucButton.setTextColor(
                  n.flat == null || level == 2 ? 0xffff6554 : level == 1 ? ORANGE : 0xff76dbbb);
              if (ref != null) {
                paused = false;
                freeze.setText("Pauza");
                stopMovie();
                reference = null;
                scope.locked = false;
                history.clear();
                if (rejected) toast("Kalibracja odrzucona. Sprawdź wzorzec i powtórz NUC.");
              }
              raw = counts;
              if (!paused) {
                status.setText(
                    raw
                        ? (n.flat == null
                            ? "RAW • skieruj na scenę z kontrastem cieplnym"
                            : "RAW po NUC • skalibruj w Opcjach")
                        : "USB    /    °C szacunkowe • ε " + emissivity);
                scope.update(f);
                capture();
              }
            });
      }
    }
    Session s = new Session();
    camera = s.active = new Camera(this, device, s::accept, s::fail);
    last = SystemClock.elapsedRealtime() + 12000;
    beginNuc();
    camera.start();
  }

  public void onRequestPermissionsResult(int code, String[] p, int[] result) {
    super.onRequestPermissionsResult(code, p, result);
    if (code == 7 && result.length > 0 && result[0] == 0) connect();
    else toast("USB wymaga dostępu do kamery");
  }

  final Runnable tick =
      new Runnable() {
        public void run() {
          long t = SystemClock.elapsedRealtime();
          if (demo && !paused) {
            scope.update(Scope.demo(t * .001));
            capture();
          }
          if (camera != null && t - last > 3000)
            reset(false, "USB    /    Brak poprawnych ramek RAW");
          ui.postDelayed(this, 80);
        }
      };

  protected void onStart() {
    super.onStart();
    ui.post(tick);
  }

  protected void onStop() {
    getPreferences(MODE_PRIVATE)
        .edit()
        .putInt("palette", palette)
        .putFloat("alarm", (float) alarm)
        .putBoolean("markers", scope.markers)
        .apply();
    ui.removeCallbacks(tick);
    if (camera != null) reset(false, "Wznów przez USB-C");
    stopMovie();
    super.onStop();
  }

  void save(int kind) {
    if (scope.frame == null) {
      toast("Brak obrazu");
      return;
    }
    boolean image = kind == 0;
    String mode = demo ? "DEMO_C" : raw ? "RAW" : "EST_C";
    ContentValues cv = new ContentValues();
    cv.put(
        "_display_name",
        "T2S_" + mode + "_" + System.currentTimeMillis() + (image ? ".png" : ".csv"));
    cv.put("mime_type", image ? "image/png" : "text/csv");
    cv.put("is_pending", 1);
    float[] frame = scope.frame;
    Bitmap shot =
        Bitmap.createBitmap(scope.getWidth(), scope.getHeight() + dp(40), Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(shot);
    c.drawColor(BG);
    scope.draw(c);
    Paint p = new Paint(1);
    p.setTextSize(dp(14));
    p.setColor(INK);
    c.drawText(
        mode + "   " + reading.getText() + "   " + limits.getText(),
        dp(6),
        shot.getHeight() - dp(12),
        p);
    new Thread(
            () -> {
              ContentResolver cr = getContentResolver();
              android.net.Uri uri = null;
              try {
                uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv);
                try (OutputStream out = cr.openOutputStream(uri)) {
                  if (image) {
                    if (!shot.compress(Bitmap.CompressFormat.PNG, 100, out))
                      throw new IOException();
                  } else {
                    BufferedWriter w = new BufferedWriter(new OutputStreamWriter(out));
                    for (int i = 0; i < N; i++) {
                      w.write(Float.toString(frame[i]));
                      w.write(i % W == 255 ? '\n' : ',');
                    }
                    w.flush();
                  }
                }
                cv.clear();
                cv.put("is_pending", 0);
                cr.update(uri, cv, null, null);
                ui.post(() -> toast("Zapisano w Pobranych"));
              } catch (Exception e) {
                if (uri != null) cr.delete(uri, null, null);
                ui.post(() -> toast("Błąd zapisu"));
              }
            })
        .start();
  }
}
