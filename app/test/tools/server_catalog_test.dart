// Keeps core/server/integrations.json, the catalogue the Labrador server
// embeds, in step with the app's. Regenerate after changing the catalogue:
//
//   UPDATE_SERVER_CATALOG=1 flutter test test/tools/server_catalog_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/declared.dart';

/// The built-in catalogue plus the shipped declared files.
List<IntegrationManifest> everything() => [
  for (final m in builtInCatalog)
    if (m.id != webApp.id) m,
  for (final f
      in (Directory('assets/integrations').listSync().whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path))))
    if (f.path.endsWith('.json'))
      DeclaredIntegration.fromJson(
        (jsonDecode(f.readAsStringSync()) as Map).cast(),
      ).manifest,
];

String generate() {
  final out = [
    for (final m in everything())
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
        'loginUserField': m.loginUserField == 'username'
            ? null
            : m.loginUserField,
        'loginSecretField': m.loginSecretField == 'password'
            ? null
            : m.loginSecretField,
        'loginExtra': m.loginExtra.isEmpty ? null : m.loginExtra,
        'graphqlPath': m.graphqlPath,
        'readPath': m.readPath,
        'authHeader': m.auth == AuthKind.header ? m.authHeader : null,
        'authPrefix': m.auth == AuthKind.header && m.authPrefix.isNotEmpty
            ? m.authPrefix
            : null,
        'authQuery': m.auth == AuthKind.apiKeyQuery && m.authQuery != 'apikey'
            ? m.authQuery
            : null,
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
