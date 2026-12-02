// Test signals for the audio quality analysis: the same synthetic music and the same
// variants (full spectrum, 16 kHz lowpass, fake 24 bit, upsampled, real Hi-Res) as
// Sillon's engine.js (`synthMusic`, `makeDemo`), so the Dart port can be compared with
// the JavaScript engine.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:yesplaymusic/quality/analysis.dart' show jsRound;
import 'package:yesplaymusic/quality/fft.dart';

/// Mulberry32 PRNG, identical to the JavaScript one (32-bit arithmetic).
double Function() mulberry32(int seed) {
  var a = seed & 0xFFFFFFFF;
  int imul(int x, int y) => (x * y) & 0xFFFFFFFF;
  return () {
    a = (a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = imul(a ^ (a >> 15), 1 | a);
    t = ((t + imul(t ^ (t >> 7), 61 | t)) & 0xFFFFFFFF) ^ t;
    return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296;
  };
}

double _polyblep(double t, double dt) {
  if (t < dt) {
    t /= dt;
    return t + t - t * t - 1;
  }
  if (t > 1 - dt) {
    t = (t - 1) / dt;
    return t * t + t + t + 1;
  }
  return 0;
}

double _mtof(num m) => 440 * math.pow(2, (m - 69) / 12).toDouble();

/// About 12 s of stereo synthetic music (a pad, an arpeggio, drums) at [sr].
List<Float64List> synthMusic(int n, int sr, int seed) {
  final rnd = mulberry32(seed);
  final out = [Float64List(n), Float64List(n)];
  final beat = sr * 60 / 96;
  const chords = [
    [57, 60, 64],
    [53, 57, 60],
    [48, 52, 55],
    [55, 59, 62],
  ];
  final ph = Float64List(8);
  var arpPh = 0.0;
  var arpEnv = 0.0;
  var arpF = 220.0;
  var lastE = -1;
  var step = 0;
  var kick = 0.0;
  var kPh = 0.0;
  var hat = 0.0;
  var sn = 0.0;
  var snPh = 0.0;
  var lpA = 0.0;
  var lpB = 0.0;
  var lpArp = 0.0;
  var nA = 0.0;
  var nB = 0.0;
  final aPad = 1 - math.exp(-2 * math.pi * 2200 / sr);
  final aArp = 1 - math.exp(-2 * math.pi * 6000 / sr);
  final dK = math.exp(-1 / (0.1 * sr));
  final dH = math.exp(-1 / (0.035 * sr));
  final dS = math.exp(-1 / (0.11 * sr));
  final dA = math.exp(-1 / (0.18 * sr));
  for (var i = 0; i < n; i++) {
    final b = i / beat;
    final e = (b * 2).floor();
    final chord = chords[(b / 4).floor() % 4];
    if (e != lastE) {
      lastE = e;
      hat = 1;
      step++;
      arpF = _mtof(chord[step % 3] + 12);
      arpEnv = 1;
      if (e % 2 == 0) kick = 1;
      if (e % 4 == 2) sn = 1;
    }
    var pL = 0.0;
    var pR = 0.0;
    for (var v = 0; v < 3; v++) {
      final f = _mtof(chord[v] - 12 * (v == 0 ? 1 : 0));
      for (var d = 0; d < 2; d++) {
        final k = v * 2 + d;
        final dt = f * (d == 1 ? 1.004 : 0.996) / sr;
        ph[k] += dt;
        if (ph[k] >= 1) ph[k] -= 1;
        final s = 2 * ph[k] - 1 - _polyblep(ph[k], dt);
        if (d == 1) {
          pR += s;
          pL += 0.55 * s;
        } else {
          pL += s;
          pR += 0.55 * s;
        }
      }
    }
    lpA += aPad * (pL - lpA);
    lpB += aPad * (pR - lpB);
    arpPh += arpF / sr;
    if (arpPh >= 1) arpPh -= 1;
    final as = (2 * arpPh - 1 - _polyblep(arpPh, arpF / sr)) * arpEnv;
    arpEnv *= dA;
    lpArp += aArp * (as - lpArp);
    kPh += 2 * math.pi * (42 + 110 * kick * kick * kick) / sr;
    final kk = math.sin(kPh) * kick * 0.55;
    kick *= dK;
    final w1 = rnd() * 2 - 1;
    final w2 = rnd() * 2 - 1;
    final hh = ((w1 - nA) * hat) * 0.16;
    final hh2 = ((w2 - nB) * hat) * 0.16;
    nA = w1;
    nB = w2;
    hat *= dH;
    snPh += 2 * math.pi * 190 / sr;
    final ss = (rnd() * 2 - 1) * sn * 0.22 + math.sin(snPh) * sn * 0.12;
    sn *= dS;
    final sh = (rnd() * 2 - 1) * 0.0; // draws a value, like the JavaScript
    out[0][i] = lpA * 0.1 + lpArp * 0.16 + kk + hh + ss + sh;
    out[1][i] = lpB * 0.1 + lpArp * 0.12 + kk + hh2 + ss;
  }
  var pk = 0.0;
  for (final c in out) {
    for (var i = 0; i < n; i++) {
      final a = c[i].abs();
      if (a > pk) pk = a;
    }
  }
  final g = 0.8 / (pk == 0 ? 1 : pk);
  for (final c in out) {
    for (var i = 0; i < n; i++) {
      c[i] *= g;
    }
  }
  return out;
}

Float64List bandFilter(
  Float64List x,
  int sr,
  double lo,
  double hi,
  double taper,
) {
  final n = x.length;
  final re = Float64List.fromList(x);
  final im = Float64List(n);
  fft(re, im);
  for (var k = 0; k <= n / 2; k++) {
    final f = k * sr / n;
    var g = 1.0;
    if (f > hi) {
      g = 0;
    } else if (f > hi - taper) {
      g = 0.5 * (1 + math.cos(math.pi * (f - (hi - taper)) / taper));
    }
    if (lo > 0) {
      if (f < lo - taper) {
        g = 0;
      } else if (f < lo) {
        g *= 0.5 * (1 - math.cos(math.pi * (f - (lo - taper)) / taper));
      }
    }
    re[k] *= g;
    im[k] *= g;
    if (k > 0 && k < n / 2) {
      re[n - k] *= g;
      im[n - k] *= g;
    }
  }
  fft(re, im, inverse: true);
  return re;
}

Float64List upsample2(Float64List x) {
  final n = x.length;
  final re = Float64List.fromList(x);
  final im = Float64List(n);
  fft(re, im);
  final r = Float64List(2 * n);
  final i2 = Float64List(2 * n);
  for (var k = 0; k < n / 2; k++) {
    r[k] = 2 * re[k];
    i2[k] = 2 * im[k];
    if (k > 0) {
      r[2 * n - k] = r[k];
      i2[2 * n - k] = -i2[k];
    }
  }
  r[n ~/ 2] = re[n ~/ 2];
  r[3 * n ~/ 2] = re[n ~/ 2];
  fft(r, i2, inverse: true);
  return r;
}

Int32List quantize(Float64List x, int bits, double Function()? rnd) {
  final sc = math.pow(2, bits - 1).toInt();
  final lim = sc - 1;
  final out = Int32List(x.length);
  for (var i = 0; i < x.length; i++) {
    final d = rnd != null ? (rnd() - rnd()) : 0.0;
    final v = jsRound(x[i] * sc + d);
    out[i] = v > lim ? lim : (v < -sc ? -sc : v.toInt());
  }
  return out;
}

class DemoSignal {
  const DemoSignal(this.ints, this.sampleRate, this.bits);
  final List<Int32List> ints;
  final int sampleRate;
  final int bits;
}

/// One of 'full', 'lp16', 'fake24', 'up88', 'hires' (see Sillon's DEMOS).
DemoSignal makeDemo(String kind, [List<Float64List>? base]) {
  const n = 1 << 19;
  final rnd = mulberry32(777 + kind.length);
  final a = base ?? synthMusic(n, 44100, 4242);
  switch (kind) {
    case 'full':
      return DemoSignal([for (final c in a) quantize(c, 16, rnd)], 44100, 16);
    case 'lp16':
      return DemoSignal(
        [for (final c in a) quantize(bandFilter(c, 44100, 0, 16000, 300), 16, rnd)],
        44100,
        16,
      );
    case 'fake24':
      return DemoSignal([
        for (final c in a)
          () {
            final q = quantize(c, 16, rnd);
            final o = Int32List(q.length);
            for (var i = 0; i < q.length; i++) {
              o[i] = q[i] * 256;
            }
            return o;
          }(),
      ], 44100, 24);
    case 'up88':
      return DemoSignal(
        [for (final c in a) quantize(upsample2(c), 24, rnd)],
        88200,
        24,
      );
    case 'hires':
      return DemoSignal([
        for (final c in a)
          () {
            final up = upsample2(c);
            final nz = Float64List(up.length);
            for (var i = 0; i < nz.length; i++) {
              nz[i] = rnd() * 2 - 1;
            }
            final band = bandFilter(nz, 88200, 24000, 40000, 800);
            for (var i = 0; i < up.length; i++) {
              up[i] += band[i] * 0.0045;
            }
            return quantize(up, 24, rnd);
          }(),
      ], 88200, 24);
  }
  throw ArgumentError.value(kind, 'kind', 'Unknown demo');
}
