// FORK CHANGE (new file): gives graphics memory back once the window has gone still.
//
// The renderer keeps the buffers of an animation (the entrance of the window, a page
// transition, the blurred page behind Now Playing) until a few more frames have been
// drawn without using them. On a window that then stays still no frame comes, so they
// stay: after the start that was about half of the graphics memory the app held.
// A moment after the last frame this draws the same picture a few more times, once.
// Nothing changes on screen.

import 'dart:async';

import 'package:flutter/scheduler.dart';

class GraphicsTidy {
  GraphicsTidy({this.quiet = const Duration(seconds: 3), this.frames = 8});

  /// How long without a frame before the extra ones are drawn (up to twice this).
  final Duration quiet;

  /// The renderer lets go of a buffer unused for four frames.
  final int frames;

  Timer? _timer;
  bool _drewSinceArmed = false;
  int _left = 0;
  bool _installed = false;
  bool _stopped = false;

  /// How many times the extra frames have been drawn.
  int rounds = 0;

  void install() {
    if (_installed || frames <= 0) return;
    _installed = true;
    // Persistent callbacks cannot be removed: this lasts as long as the program.
    SchedulerBinding.instance.addPersistentFrameCallback(_onFrame);
  }

  /// For tests: forgets the pending countdown and ignores later frames.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    _left = 0;
  }

  void _onFrame(Duration _) {
    if (_stopped) return;
    if (_left > 0) {
      // One of our own frames: it must not start the countdown again.
      if (--_left > 0) SchedulerBinding.instance.scheduleForcedFrame();
      return;
    }
    _drewSinceArmed = true;
    _timer ??= _arm();
  }

  Timer _arm() {
    _drewSinceArmed = false;
    return Timer(quiet, _check);
  }

  void _check() {
    _timer = null;
    if (_drewSinceArmed) {
      _timer = _arm();
      return;
    }
    // Hidden or minimised: nothing is drawn; the next visible frame starts over.
    if (!SchedulerBinding.instance.framesEnabled) return;
    rounds++;
    _left = frames;
    SchedulerBinding.instance.scheduleForcedFrame();
  }
}
