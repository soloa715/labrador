// Keeps core/server/integrations.json, the catalogue the Labrador server
// embeds, in step with the app's. Regenerate after changing the catalogue:
//
//   UPDATE_SERVER_CATALOG=1 flutter test test/tools/server_catalog_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/catalog.dart';

String generate() {
  final out = [
    for (final m in catalog)
      if (m.id != webApp.id)
        {
          'id': m.id,
          'name': m.name,
          'category': m.category.label,
          'ports': m.ports,
          'https': m.https,
          'healthPath': m.healthPath,
          'auth': m.auth.name,
          'secretLabel': m.auth == AuthKind.none ? null : m.secretLabel,
          'usernameLabel': m.usernameLabel,
          'loginPath': m.loginPath,
          'where': m.authHint,
          'nativeScreens': m.level >= 4,
        }..removeWhere((_, v) => v == null),
  ];
  return '${const JsonEncoder.withIndent('  ').convert(out)}\n';
}

void main() {
  test('core/server/integrations.json matches the app catalogue', () {
    final f = File('../core/server/integrations.json');
    final want = generate();
    if (Platform.environment['UPDATE_SERVER_CATALOG'] == '1') {
      f.writeAsStringSync(want);
    }
    expect(
      f.readAsStringSync(),
      want,
      reason: 'Run UPDATE_SERVER_CATALOG=1 flutter test test/tools/server_catalog_test.dart',
    );
  });
}
