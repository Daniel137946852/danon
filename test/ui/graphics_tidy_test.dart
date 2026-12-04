import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/ui/graphics_tidy.dart';

void main() {
  testWidgets('extra frames after the window goes still, then a rest', (
    tester,
  ) async {
    const quiet = Duration(seconds: 3);
    const spacing = Duration(milliseconds: 50);
    const rest = Duration(minutes: 1);
    final tidy = GraphicsTidy(
      quiet: quiet,
      frames: 5,
      spacing: spacing,
      rest: rest,
    )..install();
    var frames = 0;
    SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);

    Future<void> draw() async {
      tester.binding.scheduleFrame();
      await tester.pump();
    }

    /// Lets the whole round of extra frames happen.
    Future<void> finishRound() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(spacing);
      }
    }

    await tester.pumpWidget(const SizedBox());
    expect(tidy.rounds, 0);

    // Still being drawn: the countdown starts over.
    await tester.pump(const Duration(seconds: 2));
    await draw();
    await tester.pump(const Duration(seconds: 2));
    expect(tidy.rounds, 0);

    // Quiet at last: exactly five frames of our own, spaced, and then nothing.
    final before = frames;
    await tester.pump(quiet);
    expect(tidy.rounds, 1);
    expect(frames - before, 1);
    await finishRound();
    expect(frames - before, 5);
    await tester.pump(rest * 2);
    expect(tidy.rounds, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Something is drawn again: one more round later.
    await draw();
    await tester.pump(quiet);
    expect(tidy.rounds, 2);
    await finishRound();

    // Drawn again right after it: the next round waits for the rest to be over.
    await draw();
    await tester.pump(quiet);
    await tester.pump(quiet);
    expect(tidy.rounds, 2);
    await tester.pump(rest);
    await tester.pump(quiet);
    expect(tidy.rounds, 3);
    await finishRound();
    await tester.pump(rest * 2);
    tidy.stop();
  });
}
