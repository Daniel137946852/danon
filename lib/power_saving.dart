// FORK CHANGE (new file): Danon's power saving mode (Settings > General), off by default.
//
// When it is on, Danon uses as little as it can without changing what plays:
//  - no network of its own: no automatic update check (updater.dart) and no online lyrics
//    lookup (lyrics/service.dart; lyrics already found stay shown, from the disk);
//  - the playing indicator stands still (pages/common.dart PlayingBars): no 60 Hz clock and no
//    capture of the sound to animate it;
//  - memory goes back to Windows sooner (windows/runner/flutter_window.cpp): after 10 s behind
//    other windows instead of a minute, and every minute instead of every 3 out of sight;
//  - the quality analysis waits (quality/service.dart): what is under way finishes, nothing new
//    starts until the mode is turned off.
// The settings it overrides keep their own values and apply again once it is off. Trying one of
// these things meanwhile shows why it does not happen ([powerSavingBlocked]). Plugins are not
// touched: they are music sources.

import 'package:flutter/foundation.dart';

import 'l10n/danon.dart';
import 'ui/misc.dart' show showToast;

/// Whether power saving mode is on. Set by AppState from prefs.json; the parts it slows down
/// listen to it.
class PowerSaving extends ValueNotifier<bool> {
  PowerSaving._() : super(false);

  static final instance = PowerSaving._();

  static bool get on => instance.value;
}

/// Says that [action] (already in the language of the interface: `tr('check for updates')`)
/// waits for power saving mode to be off.
void powerSavingBlocked(String action) => showToast(
  tr('Power saving mode is on. Turn it off in Settings > General to {0}.', [action]),
  duration: const Duration(seconds: 4),
);
