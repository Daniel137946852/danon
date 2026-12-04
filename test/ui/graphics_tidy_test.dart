import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/ui/graphics_tidy.dart';

void main() {
  testWidgets('a few extra frames, once, after the window goes still', (
    tester,
  ) async {
    const quiet = Duration(seconds: 3);
    final tidy = GraphicsTidy(quiet: quiet, frames: 5)..install();
    var frames = 0;
    SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);

    await tester.pumpWidget(const SizedBox());
    expect(tidy.rounds, 0);

    // Still being drawn: the countdown starts over.
    await tester.pump(const Duration(seconds: 2));
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tidy.rounds, 0);

    // Quiet at last: exactly five frames of our own, and then nothing.
    final before = frames;
    await tester.pump(quiet);
    expect(tidy.rounds, 1);
    while (tester.binding.hasScheduledFrame) {
      await tester.pump(const Duration(milliseconds: 4));
    }
    expect(frames - before, 5);
    await tester.pump(quiet * 5);
    expect(tidy.rounds, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Something is drawn again: one more round later.
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump(quiet);
    expect(tidy.rounds, 2);
    while (tester.binding.hasScheduledFrame) {
      await tester.pump(const Duration(milliseconds: 4));
    }
    tidy.stop();
  });
}
