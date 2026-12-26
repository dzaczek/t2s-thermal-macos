package pl.t2s;

import static org.junit.Assert.*;
import static pl.t2s.Thermal.*;

import java.nio.*;
import org.junit.Test;

public class ThermalTest {
  @Test
  public void measurements() {
    float[] f = new float[N];
    f[0] = 1;
    f[1] = 7;
    f[256] = 2;
    f[257] = 6;
    assertEquals(new Stats(0, 1, 4), stats(f, 1, 1, 0, 0, false));
    assertEquals(new Stats(0, 257, 3.5f), stats(f, 1, 1, 0, 0, true));
    assertEquals(7, stats(f, 1, 0, 1, 0, true).mean(), 0);
    assertEquals(N - 1, index(256, 192));
  }

  @Test
  public void invalidFrames() {
    Thermal d = new Thermal();
    assertNull(d.decode(new byte[8], .95, null));
    assertNull(d.decode(new byte[BYTES], .95, null));
  }

  @Test
  public void reference() {
    Thermal d = new Thermal();
    ByteBuffer b = ByteBuffer.allocate(BYTES).order(ByteOrder.LITTLE_ENDIAN);
    b.putShort(0, (short) 100);
    b.putShort(2 * N + 2, (short) 8617);
    b.putFloat(2 * N + 518, 1);
    b.putFloat(2 * N + 534, 1);
    assertEquals(100, d.decode(b.array(), .95, null)[0], 0);
    assertEquals(22, d.decode(b.array(), .95, 22.)[0], .001);
    b.putShort(0, (short) 150);
    assertTrue(d.decode(b.array(), .95, null)[0] > 22);
    b.putShort(0, (short) -1);
    assertNull(d.decode(b.array(), .95, null));
  }
}
