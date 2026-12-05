// FORK CHANGE (new file): the blocks of Danon's own tabs of Settings, in the style of the
// other tabs (whose widgets are private to pages/settings.dart).

import 'package:flutter/widgets.dart';

import '../theme.dart';

/// A titled card.
class SettingsBlock extends StatelessWidget {
  const SettingsBlock(this.title, {super.key, required this.children});

  final String title;

  /// Rows, with a line between them.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      tx(title, 20, w: w700, f: F.semi),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: squircle(24, color: P.surface),
        child: Column(
          children: [
            for (final (i, row) in children.indexed) ...[
              if (i > 0) Container(height: 1, color: P.line),
              row,
            ],
          ],
        ),
      ),
    ],
  );
}

/// A setting: what it does on the left, its control on the right.
class SettingsRow extends StatelessWidget {
  const SettingsRow(this.label, this.control, {super.key, this.hint = ''});

  final String label;
  final Widget control;
  final String hint;

  @override
  Widget build(BuildContext context) => Padding(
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
        control,
      ],
    ),
  );
}