import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/state.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  late AppState app;

  setUpAll(prepareEnv);
  setUp(() => app = AppState());
  tearDown(() => app.dispose());

  test('a volume change only tells what shows the volume', () {
    var everything = 0;
    final heard = <double>[];
    app.setVolume(0.7);
    app.addListener(() => everything++);
    app.heard.addListener(() => heard.add(app.heard.value));
    app.setVolume(0.4);
    app.toggleMute();
    app.volumeBy(0.1);
    expect(heard, [0.4, 0, 0.5]);
    expect(everything, 0);
  });

  testWidgets('the volume button follows the wheel, the bar and a click', (t) async {
    await t.pumpWidget(
      appFor(
        app,
        child: const Center(
          child: VolumeSeg(
            width: 52,
            base: 64,
            radius: 22,
            bg: Color(0xFF222222),
            fill: Color(0xFF444444),
          ),
        ),
      ),
    );
    Future<void> expectShown(int percent) async {
      await t.pump();
      expect(find.text('$percent', findRichText: true), findsOneWidget);
      expect((app.volume * 100).round(), percent);
    }

    final bar = t.getRect(find.byType(VolumeSeg));
    final icon = bar.bottomCenter - const Offset(0, 32);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(icon);
    await t.pump();
    await t.pump(const Duration(seconds: 1)); // unfolded

    app.setVolume(0.5); // from elsewhere: a shortcut, MCP…
    await expectShown(50);
    await t.sendEventToBinding(
      PointerScrollEvent(position: icon, scrollDelta: const Offset(0, -60)),
    );
    await expectShown(60);
    await t.tapAt(bar.topCenter + const Offset(0, 40));
    await expectShown(75);
    await t.dragFrom(bar.topCenter + const Offset(0, 40), const Offset(0, 40));
    await expectShown(50);
    await t.tapAt(icon);
    await t.pump();
    expect(app.muted, isTrue);
    expect(find.text('50', findRichText: true), findsNothing);
    await t.pump(const Duration(seconds: 1)); // the saving of the setting
  });
}