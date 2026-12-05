// Danon: audio quality analysis, drawing code: verdict colours, the spectrogram (magma
// palette, kHz axis, cutoff line) and the average spectrum chart.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../l10n/danon.dart';
import '../../theme.dart';
import '../store.dart';
import '../verdict.dart';

/// Colour of a verdict level, from the app's own accent swatches.
Color qualityColor(VerdictLevel level) {
  final s = P.dark ? swatchesDark : swatchesLight;
  return switch (level) {
    VerdictLevel.good => s[2], // mint
    VerdictLevel.ok => s[1], // sky
    VerdictLevel.warn => s[3], // sun
    VerdictLevel.bad => s[4], // rose
    VerdictLevel.unknown => P.faint,
  };
}

/// The "magma" colour map (256 RGB triplets), as used for spectrograms.
final Uint8List _magma = _buildMagma();

Uint8List _buildMagma() {
  const stops = <(double, int, int, int)>[
    (0.00, 0x00, 0x00, 0x04),
    (0.13, 0x18, 0x0F, 0x3E),
    (0.25, 0x45, 0x10, 0x77),
    (0.38, 0x72, 0x1F, 0x81),
    (0.50, 0x9F, 0x2F, 0x7F),
    (0.63, 0xCD, 0x40, 0x71),
    (0.75, 0xF1, 0x60, 0x5D),
    (0.88, 0xFD, 0x95, 0x67),
    (1.00, 0xFC, 0xFD, 0xBF),
  ];
  final out = Uint8List(256 * 3);
  for (var i = 0; i < 256; i++) {
    final x = i / 255;
    var k = 0;
    while (k < stops.length - 2 && x > stops[k + 1].$1) {
      k++;
    }
    final a = stops[k];
    final b = stops[k + 1];
    final t = ((x - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0);
    out[i * 3] = (a.$2 + (b.$2 - a.$2) * t).round();
    out[i * 3 + 1] = (a.$3 + (b.$3 - a.$3) * t).round();
    out[i * 3 + 2] = (a.$4 + (b.$4 - a.$4) * t).round();
  }
  return out;
}

/// RGBA pixels of a spectrogram, low frequencies at the bottom.
Uint8List spectrogramPixels(SpectroData d) {
  final px = Uint8List(d.frames * d.rows * 4);
  for (var t = 0; t < d.frames; t++) {
    for (var r = 0; r < d.rows; r++) {
      final v = d.data[t * d.rows + r];
      final o = ((d.rows - 1 - r) * d.frames + t) * 4;
      px[o] = _magma[v * 3];
      px[o + 1] = _magma[v * 3 + 1];
      px[o + 2] = _magma[v * 3 + 2];
      px[o + 3] = 255;
    }
  }
  return px;
}

/// Frequencies (Hz) of the axis ticks for a spectrum up to [nyquist].
List<double> axisTicks(double nyquist) {
  final step = nyquist > 30000 ? 10000.0 : 5000.0;
  return [for (var f = 0.0; f <= nyquist - step * 0.2; f += step) f];
}

String _khzTick(double hz) => hz == 0 ? '0' : '${(hz / 1000).round()}k';

void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
  const on = 6.0;
  const off = 4.0;
  final total = (b - a).distance;
  if (total == 0) return;
  final dir = (b - a) / total;
  var d = 0.0;
  while (d < total) {
    final e = d + on > total ? total : d + on;
    canvas.drawLine(a + dir * d, a + dir * e, paint);
    d += on + off;
  }
}

class _SpectroPainter extends CustomPainter {
  _SpectroPainter(this.image, this.cutoffHz, this.nyquist, this.lineColor);
  final ui.Image? image;
  final double? cutoffHz;
  final double nyquist;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img != null) {
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else {
      canvas.drawRect(Offset.zero & size, Paint()..color = P.raised);
    }
    final c = cutoffHz;
    if (img != null && c != null && c > 0 && c < nyquist) {
      final y = size.height * (1 - c / nyquist);
      _dashedLine(
        canvas,
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = lineColor
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_SpectroPainter old) =>
      old.image != image ||
      old.cutoffHz != cutoffHz ||
      old.lineColor != lineColor;
}

/// The spectrogram of one analysed file: time to the right, frequency up (kHz axis), a
/// dashed line where a lowpass cutoff was found.
class SpectrogramView extends StatefulWidget {
  const SpectrogramView({
    super.key,
    required this.data,
    required this.nyquist,
    required this.cutoffHz,
    required this.cutoffColor,
    this.height = 220,
  });

  final SpectroData data;
  final double nyquist;
  final double? cutoffHz;
  final Color cutoffColor;
  final double height;

  @override
  State<SpectrogramView> createState() => _SpectrogramViewState();
}

class _SpectrogramViewState extends State<SpectrogramView> {
  ui.Image? _image;
  bool _loading = true;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final d = widget.data;
    ui.decodeImageFromPixels(
      spectrogramPixels(d),
      d.frames,
      d.rows,
      ui.PixelFormat.rgba8888,
      (img) {
        if (_disposed) {
          img.dispose();
          return;
        }
        setState(() {
          _image = img;
          _loading = false;
        });
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ticks = axisTicks(widget.nyquist);
    return SizedBox(
      height: widget.height,
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final f in ticks)
                  Positioned(
                    right: 6,
                    bottom: f / widget.nyquist * (widget.height - 1) - 7,
                    child: CjkText(
                      _khzTick(f),
                      style: ts(10, w: w500, c: P.faint, tnum: true),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SpectroPainter(
                        _image,
                        widget.cutoffHz,
                        widget.nyquist,
                        widget.cutoffColor,
                      ),
                    ),
                  ),
                  if (!_loading && _image == null)
                    Center(
                      child: tx(tr('Spectrogram not available'), 13, w: w500, c: P.faint),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.avg, this.dbMin, this.dbMax, this.nyquist, this.cutoffHz, this.line, this.grid, this.cut);
  final List<double> avg;
  final double dbMin;
  final double dbMax;
  final double nyquist;
  final double? cutoffHz;
  final Color line;
  final Color grid;
  final Color cut;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final db in [-40.0, -60.0, -80.0, -100.0, -120.0]) {
      if (db <= dbMin || db >= dbMax) continue;
      final y = size.height * (1 - (db - dbMin) / (dbMax - dbMin));
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (avg.length < 2) return;
    final path = Path();
    for (var i = 0; i < avg.length; i++) {
      final x = size.width * i / (avg.length - 1);
      final v = avg[i].clamp(dbMin, dbMax);
      final y = size.height * (1 - (v - dbMin) / (dbMax - dbMin));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = line.withValues(alpha: 0.12));
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    final c = cutoffHz;
    if (c != null && c > 0 && c < nyquist) {
      final x = size.width * c / nyquist;
      _dashedLine(
        canvas,
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = cut
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) =>
      old.avg != avg || old.cutoffHz != cutoffHz || old.line != line;
}

/// Average spectrum (level against frequency) of one analysed file.
class SpectrumChart extends StatelessWidget {
  const SpectrumChart({
    super.key,
    required this.data,
    required this.nyquist,
    required this.cutoffHz,
    required this.cutoffColor,
    this.height = 120,
  });

  final SpectroData data;
  final double nyquist;
  final double? cutoffHz;
  final Color cutoffColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    final ticks = axisTicks(nyquist);
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            children: [
              const SizedBox(width: 30),
              Expanded(
                child: CustomPaint(
                  painter: _SpectrumPainter(
                    data.avg,
                    data.dbMin,
                    data.dbMax,
                    nyquist,
                    cutoffHz,
                    accent,
                    P.line,
                    cutoffColor,
                  ),
                  size: Size.infinite,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const SizedBox(width: 30),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) => SizedBox(
                  height: 14,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final f in ticks)
                        Positioned(
                          left: (c.maxWidth * f / nyquist - 8).clamp(0.0, c.maxWidth),
                          child: CjkText(
                            _khzTick(f),
                            style: ts(10, w: w500, c: P.faint, tnum: true),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
