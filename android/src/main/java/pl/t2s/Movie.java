package pl.t2s;

import android.content.*;
import android.graphics.*;
import android.media.MediaRecorder;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import android.view.Surface;
import java.io.*;

final class Movie {
  private final MediaRecorder recorder = new MediaRecorder();
  private final ContentResolver resolver;
  private Uri uri;
  private Surface surface;

  Movie(ContentResolver resolver, String mode) throws IOException {
    this.resolver = resolver;
    ContentValues values = new ContentValues();
    values.put("_display_name", "T2S_" + mode + "_" + System.currentTimeMillis() + ".mp4");
    values.put("mime_type", "video/mp4");
    values.put("is_pending", 1);
    try {
      uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
      try (ParcelFileDescriptor file = resolver.openFileDescriptor(uri, "rw")) {
        recorder.setVideoSource(MediaRecorder.VideoSource.SURFACE);
        recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
        recorder.setOutputFile(file.getFileDescriptor());
        recorder.setVideoSize(768, 640);
        recorder.setVideoFrameRate(25);
        recorder.setVideoEncoder(MediaRecorder.VideoEncoder.H264);
        recorder.setVideoEncodingBitRate(4000000);
        recorder.prepare();
        surface = recorder.getSurface();
        recorder.start();
      }
    } catch (IOException | RuntimeException e) {
      release(false);
      throw e;
    }
  }

  void frame(Scope scope, String caption) {
    Canvas c = surface.lockHardwareCanvas();
    try {
      c.drawColor(Main.BG);
      c.save();
      c.scale(768f / scope.getWidth(), 576f / scope.getHeight());
      scope.draw(c);
      c.restore();
      Paint p = new Paint(1);
      p.setTextSize(25);
      p.setColor(Main.INK);
      c.drawText(caption, 16, 618, p);
    } finally {
      surface.unlockCanvasAndPost(c);
    }
  }

  boolean finish() {
    boolean ok = false;
    try {
      recorder.stop();
      ok = true;
    } catch (RuntimeException ignored) {
    }
    release(ok);
    return ok;
  }

  private void release(boolean ok) {
    recorder.release();
    if (surface != null) surface.release();
    if (uri == null) return;
    if (ok) {
      ContentValues v = new ContentValues();
      v.put("is_pending", 0);
      resolver.update(uri, v, null, null);
    } else resolver.delete(uri, null, null);
  }
}
