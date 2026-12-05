// Danon: "What's New" and update notices, the two small pills at the top right of the
// window: "Update x.y.z" when a newer version is published, and "What's New" with a dot
// until the notes of the installed version have been opened. Both open the What's New
// tab of Settings.

import 'package:flutter/widgets.dart';

import '../../l10n/danon.dart';
import '../../pages/settings.dart';
import '../../state.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../../updater.dart';
import '../service.dart';

class WhatsNewCluster extends StatelessWidget {
  const WhatsNewCluster({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    Localizations.maybeLocaleOf(context); // built again when the language changes
    final s = WhatsNewService.instance;
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([s, u]),
      builder: (context, _) {
        void open() => openSettings(app, SettingsTab.whatsNew);
        final newer = u.latest;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (newer != null) ...[
              _Pill(label: tr('Update {0}', [newer]), onTap: open, highlight: true),
              const SizedBox(width: 8),
            ],
            _Pill(label: tr("What's New"), onTap: open, dot: s.unread),
          ],
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.onTap,
    this.highlight = false,
    this.dot = false,
  });

  final String label;
  final VoidCallback onTap;

  /// Tinted with the accent colour (an update is waiting).
  final bool highlight;

  /// A small dot after the label: there is something unread.
  final bool dot;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: onTap,
      semanticLabel: label,
      builder: (_, hover, pressed) {
        final Color bg;
        if (highlight) {
          bg = accent.withValues(alpha: pressed ? 0.2 : (hover ? 0.38 : 0.28));
        } else {
          bg = P.dark
              ? wa(pressed ? 0.04 : (hover ? 0.12 : 0.08))
              : ba(pressed ? 0.04 : (hover ? 0.10 : 0.06));
        }
        return Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: squircle(13, color: bg),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              tx(label, 12, w: w700, c: hover || highlight ? P.ink : P.muted),
              if (dot) ...[
                const SizedBox(width: 7),
                Container(width: 7, height: 7, decoration: squircle(3.5, color: accent)),
              ],
            ],
          ),
        );
      },
    );
  }
}
