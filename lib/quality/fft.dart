// Danon: audio quality analysis. Pure Dart (no Flutter imports) so it can run in an
// isolate and be tested with the plain Dart VM.
//
// Radix-2 FFT, ported from Sillon's engine.js (`fftPlan` / `fft`).

import 'dart:math' as math;
import 'dart:typed_data';

class _FftPlan {
  _FftPlan(this.cos, this.sin, this.rev);
  final Float64List cos;
  final Float64List sin;
  final Uint32List rev;
}

final Map<int, _FftPlan> _plans = {};

_FftPlan _planFor(int n) {
  final cached = _plans[n];
  if (cached != null) return cached;
  if (n < 2 || (n & (n - 1)) != 0) {
    throw ArgumentError.value(n, 'n', 'FFT size must be a power of two');
  }
  final half = n >> 1;
  final cos = Float64List(half);
  final sin = Float64List(half);
  for (var i = 0; i < half; i++) {
    final a = 2 * math.pi * i / n;
    cos[i] = math.cos(a);
    sin[i] = math.sin(a);
  }
  final bits = n.bitLength - 1;
  final rev = Uint32List(n);
  for (var i = 0; i < n; i++) {
    var r = 0;
    var x = i;
    for (var j = 0; j < bits; j++) {
      r = (r << 1) | (x & 1);
      x >>= 1;
    }
    rev[i] = r;
  }
  return _plans[n] = _FftPlan(cos, sin, rev);
}

/// In-place complex FFT of [re] / [im] (same power-of-two length). With
/// [inverse] true it computes the inverse transform, scaled by 1/n.
void fft(Float64List re, Float64List im, {bool inverse = false}) {
  final n = re.length;
  final plan = _planFor(n);
  final cos = plan.cos;
  final sin = plan.sin;
  final rev = plan.rev;
  for (var i = 0; i < n; i++) {
    final j = rev[i];
    if (j > i) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  final sg = inverse ? -1.0 : 1.0;
  for (var size = 2; size <= n; size <<= 1) {
    final half = size >> 1;
    final step = n ~/ size;
    for (var i = 0; i < n; i += size) {
      var k = 0;
      for (var j = i; j < i + half; j++, k += step) {
        final l = j + half;
        final tr = re[l] * cos[k] + sg * im[l] * sin[k];
        final ti = -sg * re[l] * sin[k] + im[l] * cos[k];
        re[l] = re[j] - tr;
        im[l] = im[j] - ti;
        re[j] += tr;
        im[j] += ti;
      }
    }
  }
  if (inverse) {
    for (var i = 0; i < n; i++) {
      re[i] /= n;
      im[i] /= n;
    }
  }
}
