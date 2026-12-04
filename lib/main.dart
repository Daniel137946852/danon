import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;

import 'analytics.dart';
import 'backup/restore.dart';
import 'binding.dart';
import 'cover_color.dart';
import 'global_shortcuts.dart';
import 'l10n/l10n.dart';
import 'log.dart';
import 'lyrics/service.dart';
import 'music/local/local_source.dart';
import 'music/player.dart';
import 'media_session.dart';
import 'net/proxy.dart';
import 'quality/service.dart';
import 'shell.dart';
import 'shortcuts.dart';
import 'state.dart';
import 'track_notification.dart';
import 'ui/graphics_tidy.dart';
import 'update/handover.dart';
import 'update/service.dart';
import 'updater.dart';
import 'version.dart';
import 'whatsnew/service.dart';
import 'theme.dart';

Future<void> main([List<String> args = const []]) async {
  AppBinding.init();
  // FORK CHANGE: started by the one-click update: wait until the previous copy has saved
  // its data and ended, before anything is read.
  final afterUpdate = parseAfterUpdate(args);
  if (afterUpdate != null) await waitForHandover(afterUpdate.lockPath);
  // Open the log first so errors during later initialization are recorded too
  AppLog.init(p.join(AppState.supportDir(), 'logs'));
  AppLog.captureErrors();
  AppLog.write(
    'I',
    'Danon $appVersion starting (${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}）',
  );
  // FORK CHANGE: a backup restored in the last session takes the place of the current data
  // now, before anything reads or opens it.
  try {
    final restored = applyPendingRestore(AppState.supportDir());
    if (restored != null) {
      AppLog.write(
        restored.ok ? 'I' : 'W',
        restored.ok
            ? 'restore: applied ${restored.items.join(', ')} from ${restored.source}'
            : 'restore: not applied: ${restored.error}',
      );
    }
  } on Object catch (e) {
    AppLog.write('W', 'restore: $e');
  }
  // Network covers etc. also use the system proxy (HttpClient doesn't read macOS proxy settings itself).
  HttpOverrides.global = _AppHttpOverrides(systemProxy());
  AudioEngine.init();
  // The home page date line is formatted with DateFormat for the UI language, so load date data for all locales first
  await initializeDateFormatting();
  // Hydrate previously extracted cover colors from disk so cached covers hit synchronously on launch.
  CoverColors.instance.initDiskCache(
    p.join(AppState.resolvedCacheRoot(), 'cover_colors.json'),
  );
  // Precompute the dominant color of every cover (48×48 thumbnails, tens of ms) so pages get colors synchronously without flicker
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  await CoverColors.instance.preload(
    manifest
        .listAssets()
        .where((a) => a.startsWith('assets/covers/') && a.endsWith('.jpg'))
        .map((a) => a.substring('assets/covers/'.length, a.length - 4)),
  );
  // FORK CHANGE: graphics memory held by past animations goes back once the window is
  // still (Windows). TRIAL BUILD ONLY: the number of frames can be set to compare.
  if (Platform.isWindows) {
    final trial = int.tryParse(Platform.environment['DANON_TRIAL_FLUSH'] ?? '');
    GraphicsTidy(frames: trial ?? 8).install();
  }
  runApp(const YesPlayMusic());
  // FORK CHANGE: finishes a one-click update.
  SelfUpdate.instance.finishStartup(afterUpdate);
}

class _AppHttpOverrides extends HttpOverrides {
  _AppHttpOverrides(this.proxy);
  final HttpProxy? proxy;

  // Some image hosts reject requests with "Dart" in the UA and return 403. Adding
  // User-Agent in the headers only appends to the default value, so replace the client's userAgent instead.
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = super.createHttpClient(context)..userAgent = 'YesPlayMusic';
    if (proxy != null) c.findProxy = proxy!.findProxy;
    return c;
  }
}

class YesPlayMusic extends StatefulWidget {
  const YesPlayMusic({super.key});

  @override
  State<YesPlayMusic> createState() => _YesPlayMusicState();
}

class _YesPlayMusicState extends State<YesPlayMusic> {
  final state = AppState();
  late int _swatch = state.swatch;
  late String _lang = state.lang;
  late final _keys = ShortcutHandler(state);
  late final _globalKeys = GlobalShortcutService(state);
  late final _media = MediaSession(state);
  late final _notifications = TrackNotificationService(state);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    state.addListener(_onState);
    _keys.attach();
    _globalKeys.attach();
    _media.attach();
    _notifications.attach();
    // Refetch the library when the window comes back to the front (a song may have just been liked in the official client)
    _lifecycle = AppLifecycleListener(
      onResume: state.onAppResume,
      onExitRequested: () async {
        await _globalKeys.detach();
        await state.flushPlayerState().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        await Analytics.instance.flush(timeout: const Duration(seconds: 2));
        await QualityService.instance.flush().timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
        return AppExitResponse.exit;
      },
    );
    state.initLocalLibrary();
    state.loadPlugins();
    state.startMcpIfEnabled();
    Updater.instance.start();
    Analytics.instance.start(snapshot: state.analyticsSnapshot);
    // FORK CHANGE: audio quality analysis of the local library, in the background.
    QualityService.instance.attach(state).ignore();
    // FORK CHANGE: the release notes shipped with the program, and whether they were read.
    WhatsNewService.instance.load().ignore();
    // FORK CHANGE: online lyrics for local tracks, only when the person turned them on.
    OnlineLyricsService.instance.enabled = () => state.onlineLyrics;
    LocalSource.onlineLyrics = OnlineLyricsService.instance.forEntry;
  }

  /// Theme colors are globals; const widgets don't rebuild on their own.
  /// We used to remount the whole tree with a key, which replayed the pages' entrance animations;
  /// now every element is marked for rebuild in place, keeping state and animations.
  void _onState() {
    final swatchChanged = state.swatch != _swatch;
    final langChanged = state.lang != _lang;
    if (!swatchChanged && !langChanged) return;
    _swatch = state.swatch;
    _lang = state.lang;
    if (swatchChanged) state.applyTheme();
    if (langChanged) setState(() {});
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  void dispose() {
    state.removeListener(_onState);
    _keys.detach();
    _globalKeys.detach();
    _media.detach();
    _notifications.detach();
    _lifecycle.dispose();
    state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'Danon',
      color: const Color(0xFF0B0B0D),
      debugShowCheckedModeBanner: false,
      locale: state.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, _) {
        syncGlobalL10n(context);
        return ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            state.applyTheme();
            return KeyedSubtree(
              child: AppScope(
                state: state,
                child: DefaultTextStyle(
                  style: ts(14),
                  child: AppMenuBar(
                    app: state,
                    child: Overlay(
                      initialEntries: [
                        OverlayEntry(builder: (_) => const Shell()),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
