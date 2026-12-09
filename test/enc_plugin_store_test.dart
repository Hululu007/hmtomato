import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/enc_plugin_store.dart';
import 'package:fqapp/services/external_file_intake.dart';

void main() {
  final payload = 'WBXJS1.${base64Url.encode([1, ...List.filled(64, 7)])}';
  test('validate ok', () => expect(validateEncPluginText(payload), 65));
  test('validate rejects', () {
    expect(() => validateEncPluginText('hello'), throwsFormatException);
    expect(() => validateEncPluginText('WBXJS1.!!!'), throwsFormatException);
  });
  test('route enc', () {
    expect(
      routeExternalIntakeFile('a.webox.enc'),
      ExternalIntakeRoute.encPlugin,
    );
    expect(
      routeExternalIntakeFile('a.txt', head: 'WBXJS1.'.codeUnits),
      ExternalIntakeRoute.encPlugin,
    );
  });
}
