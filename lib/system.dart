// Small helpers for dealing with the OS: user directories, opening folders or URLs.

import 'dart:io';

/// The user's home directory (Windows has no HOME, so USERPROFILE is used).
String get homeDir =>
    Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';

/// FORK CHANGE: [text] as an address for the web browser; null when it isn't one.
Uri? webAddress(String text) {
  final u = Uri.tryParse(text.trim());
  final web = u != null && (u.isScheme('http') || u.isScheme('https')) && u.host.isNotEmpty;
  return web ? u : null;
}

/// FORK CHANGE: opens [address] in the web browser. Not with Windows' `explorer`, which opens
/// the Documents folder instead when the address holds a `=`, and cuts it at a comma.
Future<void> openWeb(Uri address) => Process.start(
  Platform.isMacOS
      ? 'open'
      : Platform.isWindows
      ? 'rundll32'
      : 'xdg-open',
  [if (Platform.isWindows) 'url.dll,FileProtocolHandler', '$address'],
  mode: ProcessStartMode.detached,
);

/// Opens a folder or http(s) URL with the system default program.
///
/// FORK CHANGE: and nothing else. [target] can come from a plugin or a restored backup, and
/// the path of a program would start it.
Future<void> openExternal(String target) async {
  final web = webAddress(target);
  if (web != null) return openWeb(web).ignore();
  if (!await Directory(target).exists()) return;
  final cmd = Platform.isMacOS
      ? 'open'
      : Platform.isWindows
      ? 'explorer'
      : 'xdg-open';
  Process.start(cmd, [target], mode: ProcessStartMode.detached).ignore();
}
