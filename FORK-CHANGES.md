# Danon: changes from YesPlayMusic

Danon is a modified version of [YesPlayMusic](https://github.com/qier222/YesPlayMusic)
(Copyright (C) 2026 0xTangerine), released under the same license, the
GNU General Public License v3.0 (see `LICENSE`). Upstream copyright notices are kept.

This file lists what this fork changes, as the GPL-3.0 asks. Every change in the
source is also marked with a `FORK CHANGE` comment.

Based on upstream `v3.1.1` (commit `42cb6b8`), with these later fixes of upstream:
`82693d1` (search rows), `d3e1f30` and `a31582a` (unavailable tracks are skipped; local files keep
Danon's own way, `AppState._passOver`), `e6900ee` (library timeline), `d810092` (a single instance;
its names are Danon's and depend on the data folder, and a copy started by the one-click update
waits for the old one), `41f622c` (selection in search fields).

## Privacy

- `lib/analytics.dart`: the GA4 measurement ID is empty, so no usage statistics are
  ever sent. Upstream ships its own ID, which reports to the original author's
  GA4 property.
- `lib/pages/settings.dart` (since 3.2.5, the author's decision): the About page no longer
  shows "Send anonymous usage statistics". The switch was on and did nothing, while saying
  that statistics were sent.
- `lib/analytics.dart` `start()` (since 3.2.6): with no ID it stops there. Upstream still made
  up a random client ID and rewrote `analytics.json` (ID and session count) at every start,
  for nothing; that file, left by earlier versions, is deleted. The rest of the file is left
  as upstream wrote it (every `event()` already returns at once without an ID).

## Updates

- `lib/updater.dart`: update checks look at this repository's releases
  (`Daniel137946852/danon`) instead of upstream's. The user agent is `Danon/<version>`.

## Removed: Sparkle / WinSparkle

Upstream's other updater (package `auto_updater`) is only used by builds made with
`--dart-define=YPM_SPARKLE=true`. Danon never builds with it, so `WinSparkle.dll` was shipped
and loaded into the program for nothing.

- `pubspec.yaml`, `pubspec.lock`, the generated plugin registrants, `lib/updater.dart`,
  `lib/whatsnew/ui/whats_new_pill.dart`, `THIRD_PARTY_NOTICES*.md`: the dependency is gone.
  `windows/CMakeLists.txt`: so is the ARM64 work-around that only concerned it.
- `lib/update/install.dart`: an update only touches the files of the new package, so the two
  DLLs left by an earlier Danon are deleted 20 s after start (never in a folder that also
  holds `YesPlayMusic.exe`).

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
  tray; sizes 16 to 256), both re-compressed without any change to their pixels. The macOS
  and Linux icons are still upstream's.
- `windows/runner/Runner.rc`: the publisher in the file properties is `Danon`; upstream's
  copyright stays, followed by Danon's.
- About page: a row crediting and linking the original project.

## Small fixes to upstream's texts

- `lib/l10n/app_{en,es,fr,it,nl,pt}.arb`: "1 track" instead of "1 tracks" (tracks, songs, albums,
  folders).

## Lighter: big covers, and the trackpad timer

- `lib/cover_copies.dart` (new), `lib/data.dart` `coverImageAt`, `lib/windows_thumbnail.dart`:
  covers taken out of music files are often 3000 pixels wide, and were decoded whole to show a
  thumbnail (0.5 s of processor at every start on the author's library, the same again for the
  Artists page). A JPEG copy of 768 pixels is made once, in the background, in
  `%LOCALAPPDATA%\Danon\Cache\covers-small`, and used for covers shown up to 512 pixels wide.
  Colour profiles are applied; transparent or turned pictures are left alone. Windows only.
- `lib/playback_artwork.dart`, `lib/mcp/playback_artwork.dart`: the cover given to Windows' media
  controls and to notifications was read back from the graphics card when it was big, at start
  and on every track change. That crashed now and then (`rx::PackPixels` in ANGLE). It now comes
  from the small copy, or is made on the processor.
- `windows/runner/flutter_window.cpp` `GestureTimerProc`: the Flutter engine follows trackpad
  gestures with a timer that fires 64 times a second for as long as the program runs, also
  minimised. It is stopped when no gesture is going on; the touch that begins one starts it.

## Added: missing files are shown

Upstream only says so when a track is played.

- `lib/music/local/local_source.dart`, `lib/pages/playlist.dart`: a liked song or a song of a
  playlist whose file is not in the library stays in its place, as a song that cannot be played
  (upstream's own look for those), with "Not in the library" where its album would be.
- `lib/quality/ui/quality_badge.dart`: "Missing" instead of the quality, for a file that was not
  there when it was needed or on a drive that is unplugged (`AppState.isMissing`).
- `lib/state.dart` `_findFoldersAgain`: when the window is used again and the drive is back, its
  songs are read again by themselves.
- Settings > Backup lists the missing files and where they were.

## Added: French for what Danon adds

Upstream speaks 17 languages; what this fork adds was in English only. It now follows the
language of the app in French, and stays in English in the others.

- `lib/l10n/danon.dart`, `lib/l10n/danon_fr.dart` (new): the words, looked up when they are
  shown. They are apart from upstream's `.arb` files, which change at every version, and in
  pure Dart: the code that writes backups or installs updates is not touched and its log
  stays in English. `lib/l10n/l10n.dart`: one line tells them the language.
- `assets/changelog.json`: a `fr` object next to the English texts. The text of a GitHub
  release has both languages and the update notice shows the right one (`plainNotes` in
  `lib/whatsnew/release.dart` puts a space before the colon in French, since 3.2.3).
- `test/l10n/danon_l10n_checks.dart`, `tool/l10n_check.dart`: read the code and fail when a
  text has no French, or French no text.

To add a text: write it in English as `tr('...')`, then add its French to `danon_fr.dart`.

## Added: audio quality analysis

Danon measures the real quality of local tracks (spectrum, lowpass cutoff, effective bit
depth, dynamics, clipping, fake stereo) and says what each file really is: authentic
lossless or Hi-Res, fake lossless, fake Hi-Res, fake bit depth, re-encoded, or a lossy
file. Nothing leaves the computer.

- `lib/quality/` (new): the analysis, in pure Dart, ported from the author's former app
  (Sillon's `engine.js`): `fft`, `analysis`, `verdict`, `container` (file headers), `wav`,
  `wav_file`, `mpv_decode` (decoding through the libmpv the app already ships, in its own
  mpv instance), `worker` (one file, in an isolate), `store` (results in
  `%APPDATA%\Danon\quality`, atomic writes one after another, spaced out for a big library,
  backup, a damaged index is set aside), `service` (background queue that follows the local
  library), `ui/` (badge, detail dialog, spectrogram, Lab page). Decoded audio is measured
  while it is read from disk, block by block, so a track is never whole in memory.
- `lib/pages/album.dart`, `lib/pages/library.dart`: a quality badge on analysed local tracks
  (nothing is shown for tracks from other sources or not analysed yet).
- `lib/pages/settings.dart`: a new Settings tab, "Audio quality" (the Lab).
- `lib/main.dart`: starts the service and saves its results on exit.
- `test/quality/`, `tool/quality_golden/`: the Dart port is compared with the JavaScript
  engine (verdict table, synthetic signals, real file headers and, with libmpv, real
  decoded audio). `test/app/plugin_ui_host_test.dart`: one flaky upstream test now waits
  for its dialog instead of racing the plugin runtime.

One pass goes beyond Sillon's engine: when the average spectrum shows no lowpass, the median
over time is looked at too. Short bursts (the harmonics of a clipped, very loud master, for
instance) can blur a wall that the track shows nearly all the time. It only counts when it is
unmistakable (a 20 dB drop, 30 dB between both sides, under 19.3 kHz) and the verdict is then
"Suspect lossless", never "Fake". Measures carry a version number: tracks measured by an
older one are analysed again.

Since 3.2.4, `container.dart` also reads AIFF/AIFC (COMM chunk, 80-bit sample rate; AIFC with
lossy compression is refused rather than judged like an MP3) and APE (descriptor and header
of 3.98 and later, or the older single header, also behind an ID3v2 tag), which Sillon did
not. `service.dart` analyses once more the AIFF and APE files an earlier version refused as
"Unrecognized format". Checked: AIFF and AIFC copies of real WAV files give the same verdict
and measures as the WAV (`test/quality/header_checks.dart` for the headers). APE was only
checked on headers built for the test: no real APE file was at hand. Since 3.2.6 a damaged
AIFF sample rate (absurd or infinite) is refused like a missing COMM chunk: before, the power of
two was computed with integers, which wrapped around, and such a file was taken as
9223372036854775807 Hz.

Since 3.2.7 a WAV is only taken as lossless when it holds PCM or float samples: μ-law, A-law,
ADPCM, MP3 and other codecs inside a WAV (also behind WAVE_FORMAT_EXTENSIBLE) are refused as
"Compressed WAV (format N)", like a compressed AIFC. Before, μ-law and A-law files came out as
"Authentic lossless" and the others said their fmt chunk was missing. WAVs whose depth
`wav_file.dart` does not read (8 or 20 bits...) are decoded through libmpv instead of failing
("WAV depth 8 is not supported"), and a WAV's length counts whole bytes per sample (20 bits are
stored in 3, the length was 20 % too long). A WAV or APE sample rate of 10 MHz or more, and an
Ogg stream with no rate or no channel, are refused as damaged. `service.dart` analyses once more
the 8-bit WAVs refused before and the compressed WAVs judged before, and a file that fails no
longer keeps the spectrogram of an earlier analysis. The size limit (900 MB of decoded audio)
now only applies to audio decoded through libmpv, which goes through a temporary file: a PCM
WAV is read in place block by block, so its memory does not grow with its length (measured: the
same peak for 20 s and 50 minutes), and it is no longer refused past 45 minutes at 44.1 kHz. The
tracks refused that way before are analysed once more (their message, which spoke of memory,
is not used any more). Checked with WAV files generated for the
purpose (8, 16, 20, 24 and 32-bit, float 32/64, mono, 6 channels, RF64, μ-law, A-law) through
the whole pipeline with libmpv, and on the author's 39 real files (same 39 verdicts).

## Added: likes and playlists for local files

Upstream has the screens (hearts on songs and albums, "Add to playlist", playlist cards and
pages, rename, delete, reorder) but only plugin sources can keep them: for local files a
heart was forgotten at the next start and there were no playlists. The local source now
offers them, with the upstream screens unchanged (one detail: the round badge of a local
playlist shows a note instead of "?", `lib/pages/playlist.dart`). Saved albums are
remembered by the id made from their tags.

- `lib/local_lists/store.dart` (new, pure Dart): `%APPDATA%\Danon\local-library.json`, atomic
  writes, a `.bak` refreshed at most every six hours, an unreadable file set aside as
  `.corrupt-<date>`, nothing changed when saving fails. A track is kept by path and size.
- `lib/music/local/local_source.dart`: the like and playlist operations. Liked songs also show
  up as a fixed "Liked Songs" playlist. Files that are away keep their places.
- `lib/state.dart`: loads the likes at startup and refreshes the pages after changes.
- Backup, restore and moved files carry and follow them (below). Nothing leaves the computer.
- `test/local_lists/`, `tool/local_lists_check.dart`.

## Added: backup, restore and moved files

A complete backup of the library as one `.zip`, a restore that never leaves the data half
replaced, and a way to find music again after it was moved. Nothing leaves the computer.

- `lib/backup/` (new, pure Dart): `create` (the zip: settings, search history, likes and
  playlists of local files, audio quality analyses and spectrograms, optionally plugins and
  their data, optionally the music with lyrics and covers; written as `.part`, read back, then
  renamed), `restore` (step 1 reads
  the whole archive, checks every name, writes the music where the person chose and stages
  the data in `restore-pending/`, touching nothing of the current data; step 2 swaps the
  staged data in at the next start, keeps the replaced data in `before-restore-<date>/`,
  and undoes the moves already done if one fails), `relink` (finds moved files by name and
  size, never guesses between equals; analyses, likes and playlist places follow), `jobs` (runs the long
  work in an isolate with progress and cancel), `manifest`, `common`, `ui/backup_tab`.
- `lib/main.dart`: applies a waiting restore first thing at startup, before the data is read.
- `lib/pages/settings.dart`: a new Settings tab, "Backup".
- `lib/quality/service.dart`, `lib/quality/store.dart`: analyses can be moved to a file's new
  path (and its spectrogram renamed) or forgotten.
- Small data files (a big library has thousands of analysis files) are read and written in
  one call each, and restored ones go straight into the staging folder.
- `test/backup/`, `tool/backup_check.dart`: round trips on a fake library (accents, emoji,
  4+ GB through zip64 checked by hand), hostile and damaged archives, rollback, relink.
  `test/pages/pages_smoke_test.dart`: the two Danon settings tabs open.

Restoring gives no rights (since 3.2.2, `lib/backup/restore.dart`). A backup file could carry a
plugin together with settings that allowed it to start programs, or point an installed plugin's
updates somewhere else. Now:

- plugins and their data are only restored after a question that names them and what they ask for;
- restored plugins never come with the right to start programs or to update by themselves;
- a backup without plugins leaves every plugin setting of this computer alone;
- the MCP server's settings and the cache folder (whose contents "Clear cache" deletes) are always
  this computer's own. `checkRestoredRights` in `test/backup/backup_checks.dart` covers all of it.

## Added: What's New and the update notice

The release notes of each version are shipped inside the program, and a notice appears when
a newer Danon is published. Nothing is downloaded before the person asks for it.

- `lib/whatsnew/` (new): `changelog` (reads `assets/changelog.json`: summary, New / Changed /
  Fixed, optional "action", "jump to" links; a damaged entry is skipped), `release` (reads
  GitHub's "latest release" answer as untrusted text: the page to open must be https on
  github.com, notes are plain text, capped), `seen_store` (`whats-new.json`: which version's
  notes were read), `service`, `ui/whats_new_tab` (Settings tab "What's New", with a dot
  while unread), `ui/whats_new_pill` (two small pills at the top right of the window:
  "Update x.y.z" and "What's New" with a dot until read).
- `assets/changelog.json` (new): the notes. The tests require an entry for the app version
  and that it is the newest one.
- `lib/version.dart`, `pubspec.yaml`: Danon's own numbering (3.2.0 was its first release,
  built on YesPlayMusic 3.1.1).
- `lib/updater.dart`: keeps the release text, date and files for the notice, and refuses a
  release page that is not on github.com. `DANON_UPDATE_API` (tests only) replaces GitHub's
  address by a fake server on the same computer; any other address is ignored. The check
  itself is unchanged: one request to GitHub's "latest release" shortly after launch then once
  a day, off when "Check for updates automatically" (Settings > About) is off.
- `lib/shell.dart`, `lib/pages/settings.dart`, `lib/main.dart`: the pills, the tab and loading.
- `tool/release_notes.dart`, `.github/workflows/build-windows.yml`: the GitHub release text
  is made from `assets/changelog.json` (and the build fails if the version has no entry).
- `test/whatsnew/`, `tool/whatsnew_check.dart`: parsing, the shipped file, untrusted release
  answers, the read mark. `test/pages/pages_smoke_test.dart`: the pill, the tab and a link.

To release: add the entry to `assets/changelog.json`, raise the version in `pubspec.yaml`
and `lib/version.dart`, get that on `main`, then either run the workflow from `main` with
"Create a draft release" ticked or push the tag `v<version>`; finally press Publish on the
draft release.

## Added: one-click update (Windows)

When a newer Danon is published, "Update now" (Settings > What's New) downloads it, installs it
over the running program and restarts. It replaces upstream's installer-based updater
(WinSparkle, removed): Danon is a portable folder.

- What leaves the computer, and only after the click: the download of the release's zip and
  `.sha256` files from `github.com`, which redirects to `*.githubusercontent.com`. No
  identifier is sent; the user agent is `Danon/<version>`.
- What is accepted: only the file `Danon-<version>-windows-x64-portable.zip` of this
  repository's releases, with a published SHA-256 (GitHub's digest and/or the `.sha256` file;
  both must agree), of the announced size. Redirects must stay on GitHub. Every name in the
  zip is checked before anything is written.
- How the files are replaced: Windows lets a running program be renamed. New files are copied
  next to the old ones, then swapped one rename at a time (old file kept as `.danon-old`); if
  a rename fails everything is renamed back. Only files that differ and that are in the zip are
  touched. Then the new copy is started and waits for the old one to have saved its data and
  quit. The `.danon-old` files are removed after the new version has been running for 20 s.
- Not offered (the release page is shown instead) when the folder cannot be written to, on
  macOS or Linux, or when the release has no checkable package.
- Limit to know: the program is not code-signed, so the update is as trustworthy as the GitHub
  account that publishes the releases. Some antivirus programs distrust programs that replace
  themselves.
- `lib/update/` (new, pure Dart except `service`): `common`, `package` (which file, from
  where), `download` (redirects, size, SHA-256), `unpack`, `install` (swap, rollback,
  cleanup), `steps`, `handover` (the new copy waits for the old one), `service`.
- `lib/whatsnew/release.dart`: reads the files of a release. `lib/whatsnew/ui/whats_new_tab.dart`:
  the button, the progress and the errors. `lib/main.dart`: the restarted copy.
- `test/update/`, `tool/update_check.dart`: which releases are accepted, a fake download
  server, hostile zips, rollback, cleanup, and the hand-over between two processes.

## Added: power saving mode (optional, since 3.2.8)

One switch, off by default (Settings > General > "Power saving"), that makes Danon use as
little as it can without changing what plays. The settings it overrides keep their own values
and apply again once it is off; trying one of the paused things meanwhile shows a toast that
says why it waits ("Power saving mode is on: turn it off (Settings > General) to ...").
Plugins are not touched (they are music sources). `lib/shell.dart` `ToastView`: a toast is at
least 36 high instead of exactly, with up to two lines, so such a sentence is not cut off (a
one-line toast looks as before).

- `lib/power_saving.dart` (new): the `PowerSaving` notifier and the toast. `lib/state.dart`:
  the `powerSaving` setting in prefs.json (so backups carry it); lyrics of local tracks not
  found while it was on are looked up again once it is off.
- No network of its own: `lib/updater.dart` stops the automatic checks (the buttons "Check for
  updates" and "Update now" in About and What's New say why they wait);
  `lib/lyrics/service.dart` and `online_lyrics.dart` ask nothing online (lyrics already found
  are still read from the disk, at once and without queueing).
- `lib/pages/common.dart` `PlayingBars`: the indicator stands still in a playing pose (or the
  paused one): off the 60 Hz `FrameClock`, so the sound is no longer captured for it either
  (`LiveSpectrum` stops capturing a few seconds after the last request).
- `windows/runner/flutter_window.cpp`: memory goes back to Windows after 10 s behind other
  windows instead of a minute, and every minute instead of every 3 while out of sight (the
  flag comes with the window "prefs" from `lib/shell.dart`).
- `lib/quality/service.dart`: `active` = enabled and not in power saving mode; what is under
  way finishes, nothing new starts, and "Analyze again", "Retry failed" and "Analyze
  everything again" wait (they would drop results with nothing to replace them); the Lab and
  the detail dialog say why.
- `lib/pages/settings.dart`, `lib/quality/ui/`, `lib/whatsnew/ui/whats_new_tab.dart`: the
  switch, and the switches it pauses shown as off with a line saying so. `lib/ui/misc.dart`
  `showToast` takes a duration (4 s for these sentences).
- `test/app/power_saving_test.dart`, `test/lyrics/lyrics_checks.dart` (step 14).

## Added: online lyrics for local tracks (optional)

Upstream reads `.lrc` files next to the tracks and timestamped lyrics in the tags. Danon adds,
off by default, a lookup of synced lyrics on [LRCLIB](https://lrclib.net) for local tracks that
have none (Settings > General > Lyrics > "Search online for missing lyrics").

- What leaves the computer, and only when the switch is on: the artist, title, album and
  length of the track being played (or prefetched), over https to `lrclib.net`, with the
  User-Agent `Danon/<version>`. No cookie, no identifier. At most one request at a time, and
  after two failures in a row nothing is asked for 5 minutes (so an offline computer does not
  wait on a timeout for every track).
- A lookup is made once per track: what is found is kept in `%APPDATA%\Danon\lyrics-online\`,
  "nothing found" is believed for 14 days, a network failure is never remembered.
- A wrong song's lyrics are worse than none: a candidate is accepted only if its title (once
  cleaned of "(Remastered)", "- Radio Edit", "feat. X"), its artist and its length (within
  3 s) agree with the track. Only synced lyrics are used (plain text is ignored, as upstream
  does for lyrics in tags). Turning the switch off stops lookups and hides what was fetched.
  Since 3.2.8 the switch is asked before every request: turned off during a lookup, at most the
  request already sent finishes, what it brings is neither kept nor shown, and a lookup waiting
  its turn (the next track) does not start. Before, the lookup under way went through its
  remaining tries (measured against a slow local fake server: 2 more requests after the switch
  was off).
- `lib/lyrics/` (new, pure Dart except `service`): `lrclib` (addresses, reading answers,
  choosing), `online_lyrics` (HTTP client, disk cache, finder), `service`.
- `lib/music/local/local_source.dart`: `lyrics()` asks the hook `LocalSource.onlineLyrics`
  when the track has no lyrics of its own (the original reading moved to a static helper).
- `lib/state.dart`, `lib/pages/settings.dart`, `lib/main.dart`: the `onlineLyrics` setting
  (in prefs.json, so backups carry it), its row, and the wiring. `DANON_LRCLIB_API` (tests
  only) replaces `https://lrclib.net` by a local fake server.
- `test/lyrics/`, `tool/lyrics_check.dart`: the protocol, the cache and the finder against a
  fake LRCLIB server (errors, timeouts, huge or garbage answers, concurrency), and how the
  local source uses the hook. `dart tool/lyrics_check.dart --real` also asks the real
  lrclib.net about a famous song.

## Fixed: crash on quitting (Windows)

`windows/runner/main.cpp`: after an app-wide quit (`exitApplication`, used by "Update now" and
"Quit Danon") the message loop ends with the window still open, and the Flutter engine was only
destroyed after `CoUninitialize`: the process ended with an access violation in
`flutter_windows.dll`. The window is now destroyed before COM is closed, as the tray's Quit
does.

## Fixed: crash at the first scan of a big library (Windows)

The first scan works out a colour for every album cover before showing the library. The
engine decodes each cover and the colour code reads it back from the graphics card; with the
hundreds of covers of a big library the NVIDIA driver (`nvwgf2umx.dll`) crashed with an access
violation, or the scan never ended (seen with 250 albums on an RTX 4070 laptop, also in
3.2.0 and with unchanged upstream code; not with a few dozen albums).

- `lib/windows_thumbnail.dart` (new): the 48x48 copy is made by the Windows Imaging Component,
  on the processor, in a background isolate.
- `lib/cover_color.dart`: uses it on Windows; the engine's way stays for other systems and for
  pictures Windows cannot read. The colour algorithm is unchanged. Resizing differs a little:
  on a sample of 27 covers, 25 colours were the same within 16/255, one differed by 19 and one
  cover with two equally strong colours got the other one. Colours already cached are kept.
- `tool/thumbnail_check.dart` (Windows).

## Fixed: rare NVIDIA driver crash (built with Flutter 3.50.2 since 3.2.3)

About one first start in two hundred ended in an access violation in `nvwgf2umx.dll` (Flutter
3.50.0 and 3.50.1, also upstream and Danon up to 3.2.2). A crash dump showed a picture being
uploaded from Flutter's IO thread (`ImageDecoderImpeller`, `GL_Flush`) while the raster thread
was creating render targets: the ANGLE race of flutter/flutter#196618 and #196846. The
big-library crash above is the same race. It is fixed by flutter/flutter#196897 (Direct3D
multithread protection), released in Flutter 3.50.2, which `.github/workflows/build-windows.yml`
now uses (upstream's own workflows still say 3.50.1). Checked before the release with Flutter's
3.50 branch: published 3.2.0 finished 3 of 12 first starts on a 5000-track library, the old
cover colour code on the fixed engine 18 of 18; 200 first starts on a small library without a
crash. Switching to the Skia renderer does not avoid it (1 crash in 120 starts).

The processor-side cover colours above stay: upstream's way reads pictures back from the
graphics card (`toByteData`), and such a read-back caused another crash (`lib/playback_artwork.dart`,
under "Lighter: big covers" above).

## Fixed: settings lost after a crash

`lib/settings_file.dart` (new): `prefs.json` was emptied and written again in place, and an unreadable one
was taken for an empty one, so a write cut short cost every setting at the next change. Files are now
replaced in one move, the last good `prefs.json` is kept as `prefs.json.bak`, and a file that cannot be
read is never written over. Also used for plugin settings (without a copy: they can be passwords), the
search history and two small switches. Checks: `test/settings_file_checks.dart`.

## Fixed: links that could start a program

`lib/system.dart`: `openExternal` gave anything to Windows' `explorer`, which starts a program when given
its path. A plugin's settings link (`link` in `plugin.json`) or a music folder from a restored backup could
therefore run one with a click. Only web addresses and existing folders are opened now, and a settings link that is not a
web address is not shown (`lib/pages/plugin_settings.dart`). Web addresses no longer go through `explorer`
either: it opens the Documents folder when one holds a `=` (the Find Plugins button) and cuts it at a comma.
`host.openURL` (`lib/plugin/runtime.dart`) uses the same code. Test: `test/system_test.dart`.

## Fixed: silent updates of plugins that may run programs

`lib/state.dart` (`_autoUpdatePlugins`): a plugin with both "Run local programs" and "Update Automatically" on
got any new version that asked for no new permission, with the right to run programs. It now waits on the
Plugins page like the versions that ask for more. Its settings say so (`lib/pages/plugin_settings.dart`); the
choice comes back when the right is taken away. Test: `test/plugin/auto_update_test.dart`.

## Fixed: MCP server open to every program

- `lib/state.dart`: "Require Bearer Token" is on, with a token, as long as MCP was never set up. A saved
  choice is kept.
- `lib/mcp/mcp_server.dart`: an empty token lets nobody in instead of everybody, and a request over 4 MB is
  refused instead of being kept in memory whole (a 300 MB one doubled the app's memory).
- Tests in `test/mcp/mcp_server_test.dart`.

## Fixed: plugins installed from somewhere else

`lib/plugin/installer.dart`:

- The folder in a GitHub link (`.../tree/main/<folder>`) could hold an encoded `..\`, drive or network share. The
  install dialog then showed the trusted repository for a plugin taken from there, and installing it moved
  that folder into the plugin directory. It now has to be inside the downloaded repository.
- Plain `http://` links and redirects are refused, except from this computer.
- Tests in `test/plugin/installer_test.dart`.

## Fixed: music stopping on a missing file

- `lib/state.dart` (`_passOver`): a local file that is gone stopped the music. The nearest track that can be
  played goes on instead, forwards or backwards. With none left, it stops and keeps its place, as before.
- A damaged file left the player "playing" at 0:00 for ever: `_checkReadable` passes it over too.
- A missing next track was looked for, and written to the log, at every position update.
- `lib/music/local/local_source.dart`: looking for a file no longer freezes the window on a dead network drive.
- Tests in `test/app/gapless_test.dart`. Tracks of plugins behave as before.

## Changed: the volume only updates its button

`AppState.heard` (`lib/state.dart`): a volume change notified the whole app, while the wheel or the bar sends
dozens a second. It has its own notifier now, like the playback position, listened to by `VolumeSeg`
(`lib/shell.dart`) and, on Linux, by `lib/media_session.dart`. Measured on two pages, alternating both versions:
about 1.3 ms of processor less per change, out of 4 to 7 ms. The rest is drawing the window. Test: `test/app/volume_test.dart`.

## Changed: the build only uses known code

`.github/workflows/build-windows.yml`: the actions are pinned to a commit instead of a tag that can be moved,
and the build stops when a package does not match its fingerprint in `pubspec.lock`.

## Fixed: WAV titles and lengths

The tag library (`audio_metadata_reader` 1.8.1) reads the text of a WAV's `LIST/INFO` chunk
as Latin-1, while tools write UTF-8 (garbled titles), and stops at a `data` chunk announced
larger than the file, as in WAVs written to a pipe (length 0:00).

- `lib/music/local/wav_tags.dart` (new): reads that text as UTF-8 when it is valid UTF-8, and
  takes the length from what the file really holds. It reads the `NAME` / `AUTH` chunks of
  AIFF the same way.
- `lib/music/local/local_source.dart`: uses it for `.wav` files (a readable ID3 value still
  comes first) and `.aiff` files. A cached one with no length or with garbled text is read
  again at the next scan.
- `lib/state.dart`: songs of a saved queue that carry those wrong values take the library's.
- `test/local_wav/`, `tool/wav_tags_check.dart`.

## Fixed: songs that lost all their tags

The same library gives up on a whole file for one odd field: an empty track number, a "CD1" or a
comment without "=" in a FLAC or Ogg cost the song its title, artist, album, cover and length. It
does not read ID3v2.2 tags (old iTunes MP3s), big-endian UTF-16, nor a FLAC that starts with an
ID3 tag.

- `lib/music/local/file_tags.dart` (new): a second reader, ported from the author's former app, that
  leaves out what is odd and keeps the rest. Only used for the files the library fails on or
  misreads: the others are read as before.
- `lib/music/local/local_source.dart`: uses it for tags and for lyrics (also those in `TXXX`,
  `SYNCEDLYRICS` and `UNSYNCEDLYRICS`). A `.lrc` file that is not UTF-8 is read when it looks like
  Western text.
- `lib/music/local/local_index.dart`: songs that seemed to have no tags are read again once.
- `test/local_tags/`, `tool/file_tags_check.dart`.

## Fixed: damaged files that took gigabytes, or a whole folder (since 3.2.3)

- `third_party/audio_metadata_reader/` (new, see its `DANON.md`): a copy of the tag library
  1.8.1, used through `dependency_overrides` in `pubspec.yaml`, with two small changes. It
  allocated every size read from a file before reading: in a test with 600 damaged copies of a
  few music files, one damaged MP3 in thirty made it take 300 MB to 3.4 GB and up to five
  seconds (1.8 GB and a frozen window for 0.75 s in Danon 3.2.2 with six such files). A size
  larger than what is left in the file is now refused, and an ID3v2 tag stops at such a frame,
  keeping the frames before it. On the author's 47 files the library reads exactly the same as
  before; on 1,400 damaged ones it takes at most 2 MB. Check in
  `test/local_tags/file_tags_checks.dart`.
- `lib/music/local/local_source.dart` `_folderWorker`: every folder is read in one background
  isolate, and one uncaught error in it lost the whole folder (its songs not updated, none at
  the first scan). A file that makes a reader fail now keeps its name and is read again next
  time (`readAgain`, saved in `local_index.json` as `again`). A file deleted after the folder
  was listed is left out: it was saved with a size of -1, which made the next start throw
  the whole index away and read everything again.

## Changed: the place in the queue is saved on its own (since 3.2.3)

`lib/state.dart`, `lib/player_state_store.dart`: while a song played, the position changed and the
whole queue was written to `player.json` every 2 seconds (encoded in a new isolate, written with a
flush). With 5000 songs queued that was 3.3 MB each time: 184 MB written in a minute, measured.
`player.json` (same format, plus `id` and `saved`) is now written when the queue, its original
order, its origin, shuffle or repeat change, compared by identity; in between, only
`{of, index, position, saved}` goes to `player-position.json`. At start the place is taken from
that file when `of` is the `id` of `player.json` and it is newer; otherwise from `player.json`
as before. Quitting still writes the whole state. Tests in `test/app/queue_test.dart`.

## Fixed: songs under paths longer than 260 characters (Windows, since 3.2.3)

`windows/runner/runner.exe.manifest`: `longPathAware`. Without it, Windows kept Danon to 260
characters even where long paths are turned on (`LongPathsEnabled`): listing a deeper folder
failed, the scan skipped it as unreadable, and its songs were missing without a word. With it
they are listed, read, analysed (mpv opens them) and played. Where Windows does not allow long
paths nothing changes. Checked on a copy of the 3.2.3 build with paths of 500 characters.

## Fixed: no lyrics for the song left paused (since 3.2.6)

`lib/state.dart` (`hydrateLocalLibrary`, `_loadRestoredLyrics`): at start, upstream loaded the
lyrics of the song restored from last time only when Play was pressed, or when the first scan
found a change in the library. After an ordinary start (library unchanged) Now Playing showed an
empty lyrics area and the bar no line until Play; after a start where something had changed they
were there: it looked random. The lyrics are now loaded as soon as the library index is read, as
upstream already did after a change. With online lyrics on, a song without lyrics of its own and
not looked up yet can be looked up at start (only that one song, as when it is played). Test in
`test/app/restored_lyrics_test.dart`.

## Changed: searches of local songs

`lib/plain_text.dart` (new), `lib/music/local/local_source.dart`, `lib/pages/playlist.dart`: accents and
styled letters do not matter, and after the songs upstream finds come those that have every word typed
somewhere in their title, artists and album. Comparing texts (`fold`) is about ten times faster. Test:
`test/plain_text_test.dart`. `lib/pages/search_results.dart`: a few results start at the top of the page
instead of its middle.

## Lighter (Windows)

Nothing visible changes. Measured on a laptop with an RTX 4070 driving the screen:

- `windows/runner/flutter_window.cpp`: five seconds after the window is minimised or closed
  to the tray, and every three minutes while it stays so, the process gives its working set
  back (`SetProcessWorkingSetSize(-1, -1)`). While playing, the private working set went from
  about 140 MB to 17 MB minimised and 40 MB in the tray; the window answered 14 ms after
  being restored. The pages come back from Windows' standby and compressed memory as they are
  used; the memory the process has committed does not change. The same happens once after a
  minute behind other windows: paused there, about 5 MB stay resident; playing, it climbs back
  to about 100 MB within minutes.
- `windows/runner/flutter_window.cpp` (`FitView`): closing to the tray hid the window without
  telling Flutter (upstream too): the view stayed "visible", so frames were still drawn and,
  on a page with the playing bars, they went on animating (2.5 % of a core against 0.45 %
  minimised). The view is now shrunk to nothing while hidden, as Windows does on minimise.
- `lib/ui/graphics_tidy.dart` (new), `lib/main.dart`: what past animations needed stays in
  graphics memory until more frames are drawn, so a still window kept it. Three seconds after
  the last frame the same picture is drawn again, 60 times over three seconds, and not again
  within 20 seconds. After the start: about 95 MB of graphics memory instead of 170 MB, for
  about a third of a second of processor time.
- `lib/music/live_spectrum.dart`: the WASAPI loopback capture for the playing bars ran all the
  time something played (a thread waking 100 times a second). It now runs only while the bars
  ask for levels.

Tried and rejected: drawing on the integrated GPU (`GpuPreference::LowPowerPreference`). With
the screen wired to the discrete GPU it cost 110 to 140 MB more memory and more processor
time, for 60 to 130 MB less dedicated memory. Rendering without the GPU is not possible with
this engine (Impeller has no software back end).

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
  SHA-256 as an artifact. A `v*` tag, or a manual run from `main` with "Create a draft
  release" ticked, also creates a DRAFT release (the tag is created when the draft is
  published; the run that this tag starts makes no second draft). No secrets, no signing.
  The zip is compressed with Deflate's strongest setting. It builds with Flutter 3.50.2
  (`FLUTTER_VERSION`), one step ahead of upstream's own workflows. Since 3.2.7 the zip also
  holds `LICENSE.txt` (the GPL-3.0 text, which the license asks to give with the program;
  upstream's zip has none).
- `pubspec.yaml` `dependency_overrides`: `audio_metadata_reader` comes from
  `third_party/audio_metadata_reader` (see its `DANON.md`); `pubspec.lock` records it as a
  path package, and `flutter pub get --enforce-lockfile` accepts it.
- `README.md`: a short "Danon" section at the top says what Danon is and where to download
  it; the rest is upstream's README, unchanged (its download table and badges describe the
  original project).
