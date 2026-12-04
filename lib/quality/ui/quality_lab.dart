// Danon: audio quality analysis, the Lab page (a tab of Settings): the real quality of
// the whole local library at a glance, with filters and a list that opens the detail of
// each track.

import 'package:flutter/widgets.dart';

import '../../l10n/danon.dart';
import '../../music/local/local_source.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../service.dart';
import '../store.dart';
import '../verdict.dart';
import 'quality_badge.dart';
import 'quality_visuals.dart';

enum _Filter { all, authentic, lossy, fake, unsure, failed, waiting }

class QualityLabTab extends StatefulWidget {
  const QualityLabTab({super.key});

  @override
  State<QualityLabTab> createState() => _QualityLabTabState();
}

class _LabRow {
  _LabRow(this.entry, this.record) : title = entry.title.toLowerCase();
  final LocalEntry entry;
  final QualityRecord? record;

  /// For sorting: lowered once, not at every comparison of a big library.
  final String title;
}

class _QualityLabTabState extends State<QualityLabTab> {
  _Filter _filter = _Filter.all;
  int _cacheVersion = -1;
  _Filter? _cacheFilter;
  List<_LabRow> _rows = const [];

  bool _matches(_Filter f, QualityRecord? r) {
    final done = r != null && r.status == QualityStatus.done && r.verdict != null;
    return switch (f) {
      _Filter.all => true,
      _Filter.authentic => done && r.verdict!.category == VerdictCategory.authentic,
      _Filter.lossy => done && r.verdict!.category == VerdictCategory.lossy,
      _Filter.fake => done && r.verdict!.category == VerdictCategory.fake,
      _Filter.unsure => done && r.verdict!.category == VerdictCategory.unknown,
      _Filter.failed => r != null && r.status == QualityStatus.error,
      _Filter.waiting => r == null,
    };
  }

  /// Fakes first, then lossy files, then the authentic ones: what deserves attention
  /// comes up top.
  int _rank(QualityRecord? r) {
    if (r == null) return 5;
    if (r.status == QualityStatus.error) return 4;
    return switch (r.verdict?.category) {
      VerdictCategory.fake => 0,
      VerdictCategory.lossy => 1,
      VerdictCategory.unknown || null => 2,
      VerdictCategory.authentic => 3,
    };
  }

  List<_LabRow> _build(QualityService q) {
    if (_cacheVersion == q.version && _cacheFilter == _filter) return _rows;
    final rows = <_LabRow>[
      for (final e in q.libraryEntries)
        if (_matches(_filter, q.recordOf(e.path))) _LabRow(e, q.recordOf(e.path)),
    ];
    rows.sort((a, b) {
      final c = _rank(a.record).compareTo(_rank(b.record));
      return c != 0 ? c : a.title.compareTo(b.title);
    });
    _cacheVersion = q.version;
    _cacheFilter = _filter;
    return _rows = rows;
  }

  @override
  Widget build(BuildContext context) {
    Localizations.maybeLocaleOf(context); // built again when the language changes
    final q = QualityService.instance;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        final s = q.summary();
        final rows = _build(q);
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1048),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _section(
                tr('Audio quality'),
                Column(
                  children: [
                    _settingRow(
                      tr('Analyze the library in the background'),
                      Toggle(value: q.enabled, onChanged: q.setEnabled),
                      hint: tr(
                        'Reads each local track once to measure its real quality: spectrum, lowpass cutoff, bit depth, dynamics. Nothing leaves your computer.',
                      ),
                    ),
                    if (q.busy || q.issue != null) ...[
                      Container(height: 1, color: P.line),
                      _progress(q),
                    ],
                    Container(height: 1, color: P.line),
                    SizedBox(
                      height: 72,
                      child: Row(
                        children: [
                          Btn(
                            label: tr('Analyze everything again'),
                            size: BtnSize.m,
                            enabled: s.total > 0,
                            onTap: q.analyzeEverything,
                          ),
                          if (s.failed > 0) ...[
                            const SizedBox(width: 10),
                            Btn(
                              label: tr('Retry {0} failed', [s.failed]),
                              size: BtnSize.m,
                              onTap: q.retryFailed,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              tx(tr('Your library'), 20, w: w700, f: F.semi),
              const SizedBox(height: 10),
              if (s.total == 0)
                tx(
                  tr('Add a music folder and its tracks will show up here.'),
                  14,
                  w: w500,
                  c: P.muted,
                  lines: null,
                )
              else ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _stat(tr('All'), s.total, P.ink, _Filter.all),
                    _stat(tr('Authentic'), s.authentic, qualityColor(VerdictLevel.good), _Filter.authentic),
                    _stat(tr('Lossy'), s.lossy, qualityColor(VerdictLevel.ok), _Filter.lossy),
                    _stat(tr('Fake or re-encoded'), s.fake, qualityColor(VerdictLevel.bad), _Filter.fake),
                    if (s.unsure > 0)
                      _stat(tr('Inconclusive'), s.unsure, P.faint, _Filter.unsure),
                    if (s.failed > 0)
                      _stat(tr('Failed'), s.failed, qualityColor(VerdictLevel.warn), _Filter.failed),
                    if (s.waiting > 0)
                      _stat(tr('Waiting'), s.waiting, P.faint, _Filter.waiting),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  height: 520,
                  decoration: squircle(24, color: P.surface),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: rows.isEmpty
                      ? Center(
                          child: tx(tr('Nothing in this category.'), 14, w: w500, c: P.faint),
                        )
                      : ListView.builder(
                          itemCount: rows.length,
                          itemExtent: 56,
                          itemBuilder: (context, i) => _row(context, rows[i]),
                        ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _section(String title, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      tx(title, 20, w: w700, f: F.semi),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: squircle(24, color: P.surface),
        child: child,
      ),
    ],
  );

  Widget _settingRow(String label, Widget right, {String hint = ''}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tx(label, 15, w: w700),
              if (hint.isNotEmpty) ...[
                const SizedBox(height: 4),
                tx(hint, 12, w: w500, c: P.faint, lines: null, h: 1.4),
              ],
            ],
          ),
        ),
        const SizedBox(width: 16),
        right,
      ],
    ),
  );

  Widget _progress(QualityService q) {
    final total = q.progressTotal;
    final done = q.progressDone;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (q.busy)
            tx(
              tr('Analyzing: {0} of {1} tracks done', [done, total]),
              13,
              w: w600,
              c: P.muted,
              tnum: true,
            ),
          if (q.busy && total > 0) ...[
            const SizedBox(height: 8),
            Container(
              height: 4,
              decoration: squircle(2, color: P.raised),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: (done / total).clamp(0.0, 1.0),
                child: Container(decoration: squircle(2, color: accent)),
              ),
            ),
          ],
          if (q.issue != null) ...[
            const SizedBox(height: 8),
            tx(trMessage(q.issue!), 12, w: w500, c: qualityColor(VerdictLevel.warn), lines: null),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, int n, Color color, _Filter f) {
    final sel = _filter == f;
    return Tap(
      onTap: () => setState(() => _filter = f),
      builder: (_, h, _) => AnimatedContainer(
        duration: fast,
        width: 150,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
        decoration: squircle(
          18,
          color: sel ? P.raised : (h ? P.surface : P.surface.withValues(alpha: 0.6)),
          side: BorderSide(color: sel ? color.withValues(alpha: 0.7) : const Color(0x00000000)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx('$n', 24, w: w800, c: color, tnum: true, f: F.wide),
            const SizedBox(height: 2),
            tx(label, 12, w: w600, c: sel ? P.ink : P.muted),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, _LabRow r) {
    final rec = r.record;
    final v = rec?.verdict;
    Widget right;
    if (v != null) {
      final a = rec!.analysis!;
      // For a file judged on its lowpass, the frequency that matters is the cut, not the
      // highest sound still measured above it.
      final cutAt = v.flags['lossyOrigin'] == true || v.flags['reencoded'] == true ? a.judgedCutoffHz : null;
      right = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tx(
            cutAt != null
                ? tr('cut at {0}', [trNumber(formatKhz(cutAt))])
                : trNumber(formatKhz(a.bandwidthHz)),
            12,
            w: w500,
            c: P.faint,
            tnum: true,
          ),
          const SizedBox(width: 12),
          QualityPill(label: tr(v.shortLabel), color: qualityColor(v.level)),
        ],
      );
    } else if (rec != null) {
      right = tx(tr('Failed'), 12, w: w600, c: qualityColor(VerdictLevel.warn));
    } else {
      right = tx(tr('Waiting'), 12, w: w500, c: P.faint);
    }
    return Tap(
      onTap: () => showQualityDetail(context, r.entry.path, r.entry.title),
      builder: (_, h, _) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: squircle(14, color: h ? P.raised : P.raised.withValues(alpha: 0)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx(r.entry.title, 14, w: w700),
                  const SizedBox(height: 2),
                  tx(
                    r.entry.artists.isEmpty ? r.entry.album : r.entry.artists.join(', '),
                    12,
                    w: w500,
                    c: P.muted,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            right,
          ],
        ),
      ),
    );
  }
}
