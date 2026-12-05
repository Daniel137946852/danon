import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/system.dart';

void main() {
  test('only web addresses go to the browser', () {
    for (final ok in [
      'https://example.com',
      'HTTP://example.com/token?a=1,2&b=3#x',
      ' https://listenbrainz.org/settings/ ',
      'http://127.0.0.1:8080/',
    ]) {
      expect(webAddress(ok), isNotNull, reason: ok);
    }
    for (final no in [
      '',
      'example.com/token',
      r'C:\Windows\System32\calc.exe',
      'C:/Windows/System32/calc.exe',
      r'\\server\share\program.exe',
      'file:///C:/Windows/System32/calc.exe',
      'ms-settings:privacy',
      'javascript:alert(1)',
      'https:',
      r'https:C:\Windows\System32\calc.exe',
      '/select,C:/Windows',
    ]) {
      expect(webAddress(no), isNull, reason: no);
    }
    // A quote or a space can't end the address and add an argument for the browser.
    expect('${webAddress('https://example.com/a" --flag')}', 'https://example.com/a%22%20--flag');
  });
}