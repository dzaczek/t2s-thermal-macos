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
    assertNull(d.decode(new byte[8], .95, null, 0, () -> {}));
    assertNull(d.decode(new byte[BYTES], .95, null, 0, () -> {}));
  }

  @Test
  public void reference() {
    Thermal d = new Thermal();
    ByteBuffer b = ByteBuffer.allocate(BYTES).order(ByteOrder.LITTLE_ENDIAN);
    b.putShort(0, (short) 100);
    b.putShort(2 * N + 2, (short) 8617);
    b.putFloat(2 * N + 518, 1);
    b.putFloat(2 * N + 534, 1);
    d.nuc = closed();
    for (int i = 0; i < 3; i++) d.nuc.observe(scene(), 1500 + i * 40, 20, () -> {});
    assertEquals(100, d.decode(b.array(), .95, null, 0, () -> {})[0], 0);
    float[] temperatures = d.decode(b.array(), .95, 22., 1800, () -> {});
    assertEquals(22, temperatures[index(128, 96)], .001);
    assertTrue(temperatures[0] > 22);
    b.putShort(0, (short) 150);
    assertTrue(d.decode(b.array(), .95, null, 0, () -> {})[0] > 22);
    b.putShort(0, (short) -1);
    assertNull(d.decode(b.array(), .95, null, 0, () -> {}));
  }

  private short[] scene() {
    short[] a = new short[N];
    java.util.Arrays.fill(a, 0, N / 2, (short) 80);
    return a;
  }

  private Nuc closed() {
    Nuc n = new Nuc();
    n.observe(scene(), 0, 20, () -> {});
    for (int i = 0; i < 18; i++) n.observe(new short[N], 600 + i * 40, 20, () -> {});
    assertFalse(n.hold());
    assertTrue(n.running);
    assertNull(n.flat);
    return n;
  }

  @Test
  public void reopeningAndDrift() {
    Nuc n = closed();
    for (int i = 0; i < 3; i++) n.observe(scene(), 1500 + i * 40, 20, () -> {});
    assertNotNull(n.flat);
    assertFalse(n.running);
    double[] temperatures = {21, 20.9, 20.7, 18, 18.1, 18.3, 20};
    int[] expected = {1, 1, 0, 2, 2, 1, 0};
    for (int i = 0; i < expected.length; i++) {
      n.observe(scene(), 2000 + i * 40, temperatures[i], () -> {});
      assertEquals(expected[i], n.level);
    }
  }

  @Test
  public void stuckShutter() {
    Nuc n = closed();
    n.observe(new short[N], 12000, 20, () -> {});
    assertFalse(n.running);
    assertNull(n.flat);
  }

  @Test
  public void noContrast() {
    Nuc n = new Nuc();
    for (int i = 0; i <= 100; i++) n.observe(scene(), 100 * i, 20, () -> {});
    assertFalse(n.running);
    assertNull(n.flat);
  }
}
