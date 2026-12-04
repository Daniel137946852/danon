// Danon: audio quality analysis, what the person sees on a track: the badge in track
// lists and the detail dialog (verdict, reasons, spectrogram, spectrum, measures).

import 'package:flutter/widgets.dart';

import '../../data.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../service.dart';
import '../store.dart';
import '../verdict.dart';
import 'quality_visuals.dart';

/// A small coloured pill with a verdict label.
class QualityPill extends StatelessWidget {
  const QualityPill({
    super.key,
    required this.label,
    required this.color,
    this.onTap,
    this.big = false,
  });

  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      height: big ? 28 : 22,
      padding: EdgeInsets.symmetric(horizontal: big ? 12 : 9),
      alignment: Alignment.center,
      decoration: squircle(big ? 14 : 11, color: color.withValues(alpha: 0.16)),
      child: tx(label, big ? 13 : 11, w: w700, c: color),
    );
    if (onTap == null) return pill;
    return Tap(onTap: onTap, builder: (_, h, _) => Opacity(opacity: h ? 0.8 : 1, child: pill));
  }
}

/// The quality badge of a track in a list. Shows nothing for tracks that are not in the
/// local library (or not analysed yet); [slot] reserves a fixed width at the right so
/// the badges of a list line up.
class QualityBadge extends StatelessWidget {
  const QualityBadge({super.key, required this.track, this.slot = 0, this.trailing = 0});

  final Track track;
  final double slot;

  /// Space added after the pill when there is one (and no [slot]).
  final double trailing;

  @override
  Widget build(BuildContext context) {
    final ref = track.ref;
    if (ref == null || ref.source != 'local') return const SizedBox.shrink();
    final q = QualityService.instance;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        final v = q.enabled || q.recordOf(ref.id) != null
            ? q.recordOf(ref.id)?.verdict
            : null;
        final pill = v == null
            ? null
            : QualityPill(
                label: v.shortLabel,
                color: qualityColor(v.level),
                onTap: () => showQualityDetail(context, ref.id, track.title),
              );
        if (slot <= 0) {
          if (pill == null) return const SizedBox.shrink();
          return Padding(padding: EdgeInsets.only(right: trailing), child: pill);
        }
        if (pill == null && !q.enabled) return const SizedBox.shrink();
        return SizedBox(
          width: slot,
          child: Align(
            alignment: Alignment.centerRight,
            child: pill ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}

/// Opens the detail dialog of the analysed file at [path].
void showQualityDetail(BuildContext context, String path, String title) {
  showDialogCard(
    context,
    title: title,
    width: 760,
    body: (close) => QualityDetail(path: path, title: title),
  );
}

String _duration(double seconds) {
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String _date(int ms) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 168,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
      decoration: squircle(14, color: P.dark ? wa(0.05) : ba(0.04)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tx(label, 11, w: w500, c: P.faint),
          const SizedBox(height: 3),
          tx(value, 14, w: w700, tnum: true),
        ],
      ),
    );
  }
}

/// The content of the detail dialog.
class QualityDetail extends StatefulWidget {
  const QualityDetail({super.key, required this.path, this.title = ''});

  final String path;
  final String title;

  @override
  State<QualityDetail> createState() => _QualityDetailState();
}

class _QualityDetailState extends State<QualityDetail> {
  late Future<SpectroData?> _spectro = QualityService.instance.spectroOf(widget.path);
  int _analysedAt = 0;

  @override
  Widget build(BuildContext context) {
    final q = QualityService.instance;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        final rec = q.recordOf(widget.path);
        if (rec != null && rec.analyzedAtMs != _analysedAt) {
          // Analysed again while the dialog is open: read the new spectrogram.
          _analysedAt = rec.analyzedAtMs;
          _spectro = q.spectroOf(widget.path);
        }
        return ScrollEdgeFade(
          child: SingleChildScrollView(child: _content(context, q, rec)),
        );
      },
    );
  }

  Widget _content(BuildContext context, QualityService q, QualityRecord? rec) {
    if (rec == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tx(
            q.isWaiting(widget.path)
                ? 'This track is waiting to be analysed.'
                : 'This track has not been analysed.',
            14,
            w: w500,
            c: P.muted,
            lines: null,
          ),
          const SizedBox(height: 16),
          Btn(
            label: 'Analyze now',
            size: BtnSize.m,
            onTap: () => q.analyzeAgain([widget.path]),
          ),
        ],
      );
    }
    if (rec.status == QualityStatus.error) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tx("This track could not be analysed.", 15, w: w700),
          const SizedBox(height: 6),
          tx(rec.error ?? 'Unknown error', 13, w: w500, c: P.muted, lines: null),
          const SizedBox(height: 16),
          Btn(
            label: 'Try again',
            size: BtnSize.m,
            onTap: () => q.analyzeAgain([widget.path]),
          ),
        ],
      );
    }
    final v = rec.verdict!;
    final a = rec.analysis!;
    final info = rec.info!;
    final color = qualityColor(v.level);
    // A wall hidden behind bursts is only drawn when the verdict rests on it.
    final cutoff = a.cutoffOk && a.cutoffHz != null && a.cutoffHz! < 0.92 * a.nyquist
        ? a.cutoffHz
        : (v.flags['lossyOrigin'] == true ? a.hiddenCutoffHz : null);
    // Only the file name, not its folders: a folder called "slowed" says nothing.
    final fileName = widget.path.split(RegExp(r'[\\/]')).last;
    final editNote = speedEditNote(v, '${widget.title} $fileName');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            QualityPill(label: v.label, color: color, big: true),
            const SizedBox(width: 12),
            if (v.score != null)
              tx('Score ${v.score}/100', 13, w: w600, c: P.muted, tnum: true),
            if (v.confidence > 0) ...[
              const SizedBox(width: 12),
              tx(
                'Confidence ${(v.confidence * 100).round()}%',
                13,
                w: w500,
                c: P.faint,
                tnum: true,
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        tx(v.summary, 14, w: w500, lines: null, h: 1.45),
        if (v.reasons.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final r in v.reasons)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: tx('•', 13, w: w700, c: P.faint),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: tx(r, 13, w: w500, c: P.muted, lines: null, h: 1.4)),
                ],
              ),
            ),
        ],
        if (editNote != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: squircle(14, color: qualityColor(VerdictLevel.warn).withValues(alpha: 0.14)),
            child: tx(
              editNote,
              13,
              w: w600,
              c: qualityColor(VerdictLevel.warn),
              lines: null,
              h: 1.45,
            ),
          ),
        ],
        const SizedBox(height: 18),
        FutureBuilder<SpectroData?>(
          future: _spectro,
          builder: (context, snap) {
            final d = snap.data;
            if (d == null) {
              return tx(
                snap.connectionState == ConnectionState.done
                    ? 'Spectrogram not available. Analyze again to rebuild it.'
                    : 'Loading the spectrogram…',
                13,
                w: w500,
                c: P.faint,
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tx('Spectrogram', 12, w: w700, c: P.faint),
                const SizedBox(height: 8),
                SpectrogramView(
                  key: ValueKey(a.version * 1000003 + rec.analyzedAtMs),
                  data: d,
                  nyquist: a.nyquist,
                  cutoffHz: cutoff,
                  cutoffColor: color,
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 30),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      tx('0:00', 10, w: w500, c: P.faint, tnum: true),
                      tx(_duration(a.seconds), 10, w: w500, c: P.faint, tnum: true),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                tx('Average spectrum', 12, w: w700, c: P.faint),
                const SizedBox(height: 8),
                SpectrumChart(
                  data: d,
                  nyquist: a.nyquist,
                  cutoffHz: cutoff,
                  cutoffColor: color,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _Tile('Format', '${info.container} · ${info.codec ?? ''}'),
            _Tile('Sample rate', '${(a.sampleRate / 1000).toStringAsFixed(a.sampleRate % 1000 == 0 ? 0 : 1)} kHz'),
            _Tile('Channels', a.monoFake ? '${info.channels ?? 2} (fake stereo)' : '${info.channels ?? '—'}'),
            if (info.lossless)
              _Tile(
                'Bit depth',
                a.bits.checked
                    ? '${a.bits.effective} used of ${a.bits.declared}'
                    : '${info.bitDepth ?? '—'}${info.isFloat ? ' (float)' : ''}',
              ),
            if (info.bitrateKbps != null)
              _Tile(
                'Bitrate',
                '${info.bitrateKbps!.round()} kb/s${info.vbr ? ' (VBR)' : ''}',
              ),
            _Tile('Duration', _duration(a.seconds)),
            _Tile('Bandwidth', formatKhz(a.bandwidthHz)),
            _Tile('Lowpass cutoff', cutoff != null ? formatKhz(cutoff) : 'none found'),
            _Tile('Peak', '${a.peakDb.toStringAsFixed(1)} dB'),
            _Tile('Average level (RMS)', '${a.rmsDb.toStringAsFixed(1)} dB'),
            _Tile('Dynamic range', '${a.dynamicRange.toStringAsFixed(1)} dB'),
            _Tile('Crest factor', '${a.crestDb.toStringAsFixed(1)} dB'),
            _Tile('Clipping', a.clipRuns == 0 ? 'none' : '${a.clipRuns} passages'),
            if (info.encoder != null && info.encoder!.isNotEmpty)
              _Tile('Encoder', info.encoder!),
            _Tile('Analysed', _date(rec.analyzedAtMs)),
          ],
        ),
        const SizedBox(height: 18),
        Btn(
          label: 'Analyze again',
          size: BtnSize.m,
          onTap: () => q.analyzeAgain([widget.path]),
        ),
      ],
    );
  }
}
