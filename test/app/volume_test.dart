import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a volume change only tells what shows the volume', () {
    final app = AppState();
    addTearDown(app.dispose);
    var everything = 0;
    final heard = <double>[];
    app.addListener(() => everything++);
    app.heard.addListener(() => heard.add(app.heard.value));
    app.setVolume(0.4);
    app.toggleMute();
    app.volumeBy(0.1);
    expect(heard, [0.4, 0, 0.5]);
    expect(everything, 0);
  });
}