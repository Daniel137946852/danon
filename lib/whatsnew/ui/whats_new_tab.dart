// Danon: "What's New" and update notices, the "What's New" tab of Settings: the update
// check, then the notes of each version (New, Changed, Fixed), newest first.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../l10n/danon.dart';
import '../../l10n/l10n.dart';
import '../../power_saving.dart';
import '../../quality/ui/quality_badge.dart';
import '../../quality/ui/quality_visuals.dart';
import '../../quality/verdict.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../../update/service.dart';
import '../../updater.dart';
import '../../version.dart';
import '../changelog.dart';
import '../release.dart';
import '../service.dart';

class WhatsNewTab extends StatefulWidget {
  const WhatsNewTab({super.key, required this.onJump});

  /// Takes the person to the page a "jump to" link names (see [ChangelogItem.jumpPath]).
  final void Function(String path) onJump;

  @override
  State<WhatsNewTab> createState() => _WhatsNewTabState();
}

class _WhatsNewTabState extends State<WhatsNewTab> {
  @override
  void initState() {
    super.initState();
    // Opening the page counts as reading the notes of the installed version.
    final s = WhatsNewService.instance;
    unawaited(
      s.load().then((_) {
        if (mounted) s.markRead();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = WhatsNewService.instance;
    final u = Updater.instance;
    final l = context.l10n;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1048),
      child: ListenableBuilder(
        listenable: Listenable.merge([s, u, SelfUpdate.instance, PowerSaving.instance]),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _updates(l, u),
            const SizedBox(height: 28),
            if (!s.loaded)
              tx(tr('Loading…'), 14, w: w500, c: P.muted)
            else if (s.releases.isEmpty)
              tx(
                tr('The release notes could not be read.'),
                14,
                w: w500,
                c: P.muted,
                lines: null,
              )
            else
              for (final r in s.releases) ...[
                _release(r, installed: releaseOf([r], appVersion) != null),
                const SizedBox(height: 16),
              ],
            const SizedBox(height: 4),
            tx(
              tr('Danon {0} · based on YesPlayMusic (GPL-3.0)', [appVersion]),
              12,
              w: w500,
              c: P.faint,
            ),
          ],
        ),
      ),
    );
  }

  // ───────── update check ─────────

  Widget _updates(AppLocalizations l, Updater u) {
    final self = SelfUpdate.instance;
    final newer = u.latest;
    final published = isoDay(u.latestPublished);
    final status = u.statusText(l);
    final release = u.latestRelease;
    final package = self.packageFor(release);
    // One click is offered only when the release can be checked and this copy can be replaced.
    final oneClick = newer != null && package != null && self.blocked == null;
    final working = self.phase != UpdatePhase.idle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tx(tr('Updates'), 20, w: w700, f: F.semi),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: squircle(
            24,
            color: P.surface,
            side: newer == null
                ? BorderSide.none
                : BorderSide(color: accent.withValues(alpha: 0.6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          tx(
                            newer == null
                                ? 'Danon $appVersion'
                                : tr('Danon {0} is available', [newer]),
                            15,
                            w: w700,
                          ),
                          const SizedBox(height: 4),
                          tx(
                            [
                              if (newer != null) tr('You have {0}.', [appVersion]),
                              if (newer != null && published.isNotEmpty)
                                tr('Published {0}.', [published]),
                              if (newer == null && status.isNotEmpty) status,
                              if (newer == null && status.isEmpty)
                                PowerSaving.on
                                    ? tr('Automatic checks are paused while power saving mode is on.')
                                    : u.autoCheck
                                    ? tr(
                                        'Danon looks for a newer version once a day. Nothing is downloaded until you ask for it.',
                                      )
                                    : tr('Automatic checks are off (Settings → About).'),
                            ].join(' '),
                            12,
                            w: w500,
                            c: P.faint,
                            lines: null,
                            h: 1.4,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    if (oneClick) ...[
                      Btn(label: tr('Release page'), onTap: u.openDownload),
                      const SizedBox(width: 10),
                      Btn(
                        label: self.phase == UpdatePhase.failed ? tr('Try again') : tr('Update now'),
                        icon: 'download',
                        kind: BtnKind.primary,
                        enabled: !self.busy,
                        onTap: () => PowerSaving.on
                            ? powerSavingBlocked(tr('update Danon'))
                            : self.start(release!),
                      ),
                    ] else if (newer != null)
                      Btn(
                        label: l.aboutDownloadVersion(newer),
                        kind: BtnKind.primary,
                        onTap: u.openDownload,
                      )
                    else
                      Btn(
                        label: u.checking ? l.aboutChecking : l.aboutCheckUpdate,
                        enabled: !u.checking && !self.busy,
                        onTap: () => PowerSaving.on
                            ? powerSavingBlocked(tr('check for updates'))
                            : u.check(manual: true),
                      ),
                  ],
                ),
              ),
              if (working) ...[
                Container(height: 1, color: P.line),
                _updating(self),
              ],
              if (newer != null) ...[
                if (!working) ...[
                  Container(height: 1, color: P.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: tx(
                      oneClick
                          ? tr(
                              'Update now downloads Danon {0} from GitHub ({1}), '
                              'checks it against its published SHA-256, replaces the program files and restarts Danon. '
                              'Your library, settings and analyses stay where they are.',
                              [newer, _megabytes(package.size)],
                            )
                          : [
                              self.blocked == null
                                  ? tr('This release cannot be installed from inside the app.')
                                  : trMessage(self.blocked!),
                              tr(
                                'To update: download the new version, close Danon, and unzip it over the old one '
                                '(or anywhere). Your library, settings and analyses stay where they are.',
                              ),
                            ].join(' '),
                      12,
                      w: w500,
                      c: P.muted,
                      lines: null,
                      h: 1.45,
                    ),
                  ),
                ],
                if (u.latestNotes.isNotEmpty) ...[
                  Container(height: 1, color: P.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: SingleChildScrollView(
                        child: tx(
                          plainNotes(notesIn(uiLanguage, u.latestNotes), language: uiLanguage),
                          12,
                          w: w500,
                          c: P.muted,
                          lines: null,
                          h: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  static String _megabytes(int bytes) => trNumber('${(bytes / (1 << 20)).toStringAsFixed(1)} MB');

  /// What the one-click update is doing, or why it stopped.
  Widget _updating(SelfUpdate self) {
    final failed = self.phase == UpdatePhase.failed;
    final text = switch (self.phase) {
      UpdatePhase.downloading => tr('Downloading: {0} of {1}', [
        _megabytes(self.received),
        _megabytes(self.total),
      ]),
      UpdatePhase.installing => tr('Checking and installing…'),
      UpdatePhase.restarting => tr('Restarting Danon…'),
      UpdatePhase.failed =>
        self.error == null ? tr('The update failed.') : trMessage(self.error!),
      UpdatePhase.idle => '',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tx(
                  text,
                  13,
                  w: w600,
                  c: failed ? qualityColor(VerdictLevel.warn) : P.muted,
                  lines: null,
                  h: 1.45,
                  tnum: true,
                ),
                if (self.phase == UpdatePhase.downloading && self.total > 0) ...[
                  const SizedBox(height: 8),
                  Container(
                    height: 4,
                    decoration: squircle(2, color: P.raised),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: (self.received / self.total).clamp(0.0, 1.0),
                      child: Container(decoration: squircle(2, color: accent)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (self.phase == UpdatePhase.downloading) ...[
            const SizedBox(width: 16),
            Btn(label: tr('Cancel'), size: BtnSize.s, onTap: self.cancel),
          ],
        ],
      ),
    );
  }

  // ───────── one release ─────────

  Widget _release(ChangelogRelease r, {required bool installed}) {
    final warn = qualityColor(VerdictLevel.warn);
    final jumps = <String, String>{};
    for (final it in r.items) {
      if (it.jumpPath != null && it.jumpLabel != null) {
        jumps.putIfAbsent(it.jumpPath!, () => it.jumpLabel!);
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
      decoration: squircle(24, color: P.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              tx(tr('Version {0}', [r.version]), 18, w: w700, f: F.semi),
              if (installed) ...[
                const SizedBox(width: 10),
                QualityPill(label: tr('Installed'), color: accent),
              ],
              const Spacer(),
              if (r.date.isNotEmpty) tx(r.date, 12, w: w500, c: P.faint, tnum: true),
            ],
          ),
          const SizedBox(height: 10),
          tx(r.summary, 14, w: w500, c: P.muted, lines: null, h: 1.5),
          if (r.action != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: squircle(14, color: warn.withValues(alpha: 0.14)),
              child: tx(
                tr('Action required: {0}', [r.action]),
                13,
                w: w600,
                c: warn,
                lines: null,
                h: 1.45,
              ),
            ),
          ],
          _list(tr('New'), r.added),
          _list(tr('Changed'), r.changed),
          _list(tr('Fixed'), r.fixed),
          if (jumps.isNotEmpty) ...[
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                tx(tr('Jump to'), 12, w: w600, c: P.faint),
                for (final e in jumps.entries)
                  Btn(
                    label: '${tr(e.value)} →',
                    size: BtnSize.s,
                    onTap: () => widget.onJump(e.key),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _list(String title, List<ChangelogItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tx(title, 13, w: w700, c: P.faint),
          const SizedBox(height: 8),
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7, right: 12),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: squircle(3, color: accent),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tx(it.title, 14, w: w700, lines: null, h: 1.35),
                        if (it.text.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          tx(it.text, 13, w: w500, c: P.muted, lines: null, h: 1.45),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
