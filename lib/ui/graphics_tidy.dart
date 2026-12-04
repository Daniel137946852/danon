// FORK CHANGE (new file): gives graphics memory back once the window has gone still.
//
// The renderer and the graphics driver keep what an animation needed (the entrance of
// the window, a page transition, the blurred page behind Now Playing) and let go of it
// little by little as further frames are drawn. A window that then stays still draws
// none: after the start about half of the graphics memory the app held was of that kind.
// A moment after the last frame this draws the same picture again, a few dozen times
// over about three seconds. Nothing changes on screen.

import 'dart:async';

import 'package:flutter/scheduler.dart';

class GraphicsTidy {
  GraphicsTidy({
    this.quiet = const Duration(seconds: 3),
    this.frames = 60,
    this.spacing = const Duration(milliseconds: 50),
    this.rest = const Duration(seconds: 20),
  });

  /// How long without a frame before the extra ones are drawn (up to twice this).
  final Duration quiet;

  /// How many frames are drawn again, [spacing] apart.
  final int frames;
  final Duration spacing;

  /// No second round sooner than this after the end of one.
  final Duration rest;

  /// Counts down to the next round; waits for the next of our frames during one.
  Timer? _timer;

  /// Runs after a round.
  Timer? _resting;
  bool _drew = false;
  bool _due = false;
  int _left = 0;
  bool _installed = false;
  bool _stopped = false;

  /// How many rounds have been started.
  int rounds = 0;

  void install() {
    if (_installed || frames <= 0) return;
    _installed = true;
    // Persistent callbacks cannot be removed: this lasts as long as the program.
    SchedulerBinding.instance.addPersistentFrameCallback(_onFrame);
  }

  /// For tests: drops every countdown and ignores later frames.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _resting?.cancel();
    _timer = _resting = null;
    _left = 0;
  }

  void _onFrame(Duration _) {
    if (_stopped) return;
    if (_left > 0) {
      // One of our own frames: it must not start the countdown again.
      _timer?.cancel();
      if (--_left > 0) {
        _timer = Timer(spacing, SchedulerBinding.instance.scheduleForcedFrame);
      } else {
        _timer = null;
        _rest();
      }
      return;
    }
    _drew = true;
    _timer ??= _countDown();
  }

  Timer _countDown() {
    _drew = false;
    return Timer(quiet, _check);
  }

  void _check() {
    _timer = null;
    if (_drew) {
      _timer = _countDown();
      return;
    }
    // Hidden or minimised: nothing is drawn; the next visible frame starts over.
    if (!SchedulerBinding.instance.framesEnabled) return;
    if (_resting != null) {
      _due = true;
      return;
    }
    rounds++;
    _left = frames;
    SchedulerBinding.instance.scheduleForcedFrame();
  }

  void _rest() {
    _drew = false;
    _resting = Timer(rest, () {
      _resting = null;
      if (_due) {
        _due = false;
        _timer ??= _countDown();
      }
    });
  }
}
