import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/settings_file.dart';
import 'package:yesplaymusic/state.dart';

import '../pages/pages_smoke_test.dart' show prepareEnv;

Map<String, String> _plugin(String id, String version) => {
  'plugin.json': jsonEncode({
    'id': id,
    'name': id,
    'version': version,
    'main': 'index.js',
    'permissions': {
      'process': ['danon-no-such-program'],
    },
  }),
  'index.js': 'export async function search() { return {}; }',
};

void main() {
  setUpAll(prepareEnv);

  test('a plugin allowed to run programs is not updated silently', () async {
    HttpOverrides.global = null;
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final id = p.basenameWithoutExtension(req.uri.path);
      asked.add(id);
      final a = Archive();
      for (final e in _plugin(id, '2.0.0').entries) {
        a.addFile(ArchiveFile.string(e.key, e.value));
      }
      req.response.add(ZipEncoder().encode(a));
      await req.response.close();
    });
    final app = AppState();
    addTearDown(() async {
      for (final s in app.plugins) {
        await s.close();
      }
      app.dispose();
      await server.close(force: true);
    });

    const ids = ['demo.plain', 'demo.rights'];
    for (final id in ids) {
      final dir = Directory(p.join(AppState.pluginsDir(), id))..createSync(recursive: true);
      for (final e in _plugin(id, '1.0.0').entries) {
        File(p.join(dir.path, e.key)).writeAsStringSync(e.value);
      }
      app.pluginUpdates[id] = '2.0.0';
    }
    saveSettings(p.join(AppState.supportDir(), 'prefs.json'), {
      'autoUpdatePlugins': ids,
      'allowPrograms': ['demo.rights'],
      'pluginOrigins': {for (final id in ids) id: 'http://127.0.0.1:${server.port}/$id.zip'},
    });
    await app.loadPlugins();
    await app.checkPluginUpdates(force: true);

    String version(String id) => app.plugins.singleWhere((s) => s.id == id).info.version;
    expect(version('demo.plain'), '2.0.0');
    expect(version('demo.rights'), '1.0.0');
    expect(asked, ['demo.plain']);
    expect(app.pluginUpdates.keys, ['demo.rights'], reason: 'still offered on the Plugins page');
  });
}