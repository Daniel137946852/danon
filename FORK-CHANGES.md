# Danon: changes from YesPlayMusic

Danon is a modified version of [YesPlayMusic](https://github.com/qier222/YesPlayMusic)
(Copyright (C) 2026 0xTangerine), released under the same license, the
GNU General Public License v3.0 (see `LICENSE`). Upstream copyright notices are kept.

This file lists what this fork changes, as the GPL-3.0 asks. Every change in the
source is also marked with a `FORK CHANGE` comment.

Based on upstream `v3.1.1` (commit `42cb6b8`).

## Privacy

- `lib/analytics.dart`: the GA4 measurement ID is empty, so no usage statistics are
  ever sent. Upstream ships its own ID, which reports to the original author's
  GA4 property.

## Updates

- `lib/updater.dart`: update checks look at this repository's releases
  (`Daniel137946852/danon`) instead of upstream's. The user agent is `Danon/<version>`.

## Name and identity

- Application name is **Danon**: window title, About page, executable
  (`Danon.exe`), Windows file properties, tray tooltip, notification identity
  (AppUserModelID `Daniel137946852.Danon`).
- Data folders are `Danon` instead of `YesPlayMusic` (`%APPDATA%\Danon`,
  `%LOCALAPPDATA%\Danon\Cache`; same on macOS and Linux), so Danon never shares
  settings, library index, plugins or cache with an installed YesPlayMusic.
  `windows/runner/window_frame.cpp` and `AppState.supportDir()` must stay in sync.
- Application icon is the Danon logo: `assets/app_icon.png` (About page, notification
  icon) and `windows/runner/resources/app_icon.ico` (executable, window, taskbar and
  tray; sizes 16 to 256). The macOS and Linux icons are still upstream's.
- About page: a row crediting and linking the original project.

## Left as upstream on purpose

- Dart package name (`yesplaymusic`), method channel names, plugin identifiers
  (`yesplaymusic.*`, `ypm_*`) and MCP server identifiers: internal names that
  plugins and tools may depend on.
- Translation files (the plugin "requires YesPlayMusic x.y" messages refer to
  upstream's plugin API version).
- `windows/packaging/installer.iss` (Inno Setup installer): not used by this fork.
- Upstream's workflows (`ci.yml`, `release.yml`, `landing.yml`, `winget.yml`) stay in the
  tree to keep merges from upstream simple, but they are disabled in this fork's
  Actions settings.

## Build

- `.github/workflows/build-windows.yml` (new): runs `flutter analyze` and
  `flutter test`, builds the Windows x64 release and publishes a portable zip with its
  SHA-256 as an artifact. A `v*` tag also creates a draft release. No secrets, no signing.
