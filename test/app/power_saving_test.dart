// FORK CHANGE (new file): Danon's power saving mode (lib/power_saving.dart).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/l10n/app_localizations.dart';
import 'package:yesplaymusic/pages/common.dart';
import 'package:yesplaymusic/power_saving.dart';
import 'package:yesplaymusic/quality/service.dart';
import 'package:yesplaymusic/ui/frame_clock.dart';
import 'package:yesplaymusic/ui/misc.dart' show toast;
import 'package:yesplaymusic/updater.dart';

void main() {
  tearDown(() => PowerSaving.instance.value = false);

  group('playing indicator', () {
    late Duration t;
    late FrameClock clock;

    setUp(() {
      t = Duration.zero;
      clock = FrameClock(now: () => t, watchLifecycle: false);
    });

    Widget bars({bool playing = true}) => Directionality(
      textDirection: TextDirection.ltr,
      child: PlayingBars(playing: playing, color: const Color(0xFFFFFFFF), clock: clock),
    );

    List<double> levels(WidgetTester tester) =>
        playingBarsLevels(tester.state(find.byType(PlayingBars)));

    testWidgets('stands still in power saving mode, and moves again after', (tester) async {
      await tester.pumpWidget(bars());
      expect(clock.listeners, 1);

      PowerSaving.instance.value = true;
      await tester.pump();
      expect(clock.listeners, 0);
      expect(clock.running, isFalse);
      final still = levels(tester);
      expect(still.any((v) => v > 0.2), isTrue, reason: 'a playing pose, not dots');

      t += const Duration(seconds: 1);
      clock.tick();
      await tester.pump();
      expect(levels(tester), still);

      PowerSaving.instance.value = false;
      await tester.pump();
      expect(clock.listeners, 1);
      expect(clock.running, isTrue);
    });

    testWidgets('started in power saving mode: never on the clock', (tester) async {
      PowerSaving.instance.value = true;
      await tester.pumpWidget(bars());
      expect(clock.listeners, 0);
      expect(levels(tester).any((v) => v > 0.2), isTrue);

      // Paused: the paused pose (dots), still without the clock.
      await tester.pumpWidget(bars(playing: false));
      expect(clock.listeners, 0);
      expect(levels(tester), everyElement(0.0));
    });
  });

  test('the quality analysis waits, and goes on after', () {
    final q = QualityService.instance;
    q.enabled = true;
    expect(q.active, isTrue);
    PowerSaving.instance.value = true;
    expect(q.active, isFalse);
    PowerSaving.instance.value = false;
    expect(q.active, isTrue);
  });

  test('no automatic update check (not even an attempt)', () async {
    final u = Updater.instance;
    final l = lookupAppLocalizations(const Locale('en'));
    PowerSaving.instance.value = true;
    await u.check();
    expect(u.checking, isFalse);
    // A check that ran would say "up to date", "new version" or "failed".
    expect(u.statusText(l), isEmpty);
  });

  testWidgets('trying something it pauses says why it waits', (tester) async {
    powerSavingBlocked('check for updates');
    expect(toast.value, 'Power saving mode is on. Turn it off in Settings > General to check for updates.');
    await tester.pump(const Duration(seconds: 3));
    expect(toast.value, isNotNull, reason: 'long enough to be read');
    await tester.pump(const Duration(seconds: 2));
    expect(toast.value, isNull);
  });
}
