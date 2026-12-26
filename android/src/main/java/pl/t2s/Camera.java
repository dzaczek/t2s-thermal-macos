package pl.t2s;

import android.content.Context;
import android.graphics.PixelFormat;
import android.hardware.usb.*;
import android.media.ImageReader;
import android.os.*;
import com.serenegiant.usb.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;

final class Camera implements USBMonitor.OnDeviceConnectListener {
  private final USBMonitor monitor;
  private final UsbDevice device;
  private final Consumer<byte[]> frames;
  private final Consumer<String> error;
  private final ExecutorService worker = Executors.newSingleThreadExecutor();
  private UVCCamera camera;
  private ImageReader sink;
  private volatile boolean streaming, closed;

  static UsbDevice find(Context c) {
    for (UsbDevice d : c.getSystemService(UsbManager.class).getDeviceList().values()) {
      int id = d.getVendorId() << 16 | d.getProductId();
      if (id == 0x15140001 || id == 0x04b40100) return d;
    }
    return null;
  }

  Camera(Context c, UsbDevice d, Consumer<byte[]> frames, Consumer<String> error) {
    this.frames = frames;
    this.error = error;
    device = d;
    monitor = new USBMonitor(c, this);
  }

  void start() {
    monitor.register();
    monitor.requestPermission(device);
  }

  public void onAttach(UsbDevice d) {}

  public void onDetach(UsbDevice d) {
    if (device.equals(d)) error.accept("Odłączono USB");
  }

  public void onDeviceClose(UsbDevice d, USBMonitor.UsbControlBlock b) {}

  public void onCancel(UsbDevice d) {
    error.accept("Brak dostępu USB");
  }

  public void onError(UsbDevice d, USBMonitor.USBException e) {
    error.accept("Błąd USB");
  }

  public synchronized void onDeviceOpen(UsbDevice d, USBMonitor.UsbControlBlock b, boolean fresh) {
    if (closed || !device.equals(d)) return;
    worker.execute(
        () -> {
          if (closed || camera != null) return;
          try {
            int type = UVCCamera.UVC_VS_FRAME_UNCOMPRESSED;
            camera = new UVCCamera(new UVCParam(new Size(type, 256, 196, 25, List.of(25)), 0));
            if (camera.open(b) != 0) throw new IllegalStateException("Błąd otwarcia UVC");
            camera.setPreviewSize(256, 196, type, 25);
            sink = ImageReader.newInstance(256, 196, PixelFormat.RGBA_8888, 3);
            sink.setOnImageAvailableListener(
                r -> {
                  try (android.media.Image img = r.acquireLatestImage()) {
                  } catch (IllegalStateException ignored) {
                  }
                },
                new Handler(Looper.getMainLooper()));
            camera.setPreviewDisplay(sink.getSurface());
            camera.setFrameCallback(
                buffer -> {
                  if (!streaming || closed || buffer.remaining() != Thermal.BYTES) return;
                  byte[] bytes = new byte[Thermal.BYTES];
                  buffer.get(bytes);
                  frames.accept(bytes);
                },
                UVCCamera.PIXEL_FORMAT_RAW);
            camera.startPreview();
            Thread.sleep(250);
            send(0x8020);
            Thread.sleep(200);
            send(0x8004);
            streaming = true;
          } catch (Exception e) {
            error.accept("UVC • " + e.getMessage());
          }
        });
  }

  synchronized void shutter(Nuc cycle) {
    if (closed) return;
    worker.execute(
        () -> {
          try {
            for (int i = 0; i < 40 && !closed && cycle.hold(); i++) {
              send(0x8000);
              Thread.sleep(250);
            }
          } catch (Exception e) {
            if (!closed) error.accept("Błąd migawki NUC");
          }
        });
  }

  private void send(int value) {
    byte[] bytes = {(byte) value, (byte) (value >> 8)};
    if (camera
            .getUsbControlBlock()
            .getConnection()
            .controlTransfer(0x21, 1, 0x0b00, 0x0100, bytes, 2, 1000)
        != 2) throw new IllegalStateException("Brak sterowania RAW");
  }

  synchronized void close() {
    if (closed) return;
    closed = true;
    worker.execute(
        () -> {
          try {
            if (camera != null) camera.destroy();
          } finally {
            if (sink != null) sink.close();
            monitor.destroy();
          }
        });
    worker.shutdown();
  }
}
