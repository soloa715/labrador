// The in-app "Set up with an AI agent" prompt is a copy of
// docs/agent-setup-prompt.md. After editing the doc:
//
//   cp ../docs/agent-setup-prompt.md assets/agent-setup-prompt.md
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app ships the same agent prompt as the docs', () {
    expect(
      File('assets/agent-setup-prompt.md').readAsStringSync(),
      File('../docs/agent-setup-prompt.md').readAsStringSync(),
    );
  });

  test('the prompt only uses server routes that exist', () {
    final prompt = File('../docs/agent-setup-prompt.md').readAsStringSync();
    final server = File('../core/server/server.go').readAsStringSync();
    final routes = RegExp(r'/api/[a-z]+')
        .allMatches(prompt)
        .map((m) => m[0]!)
        .toSet();
    expect(
      routes,
      containsAll(['/api/setup', '/api/services', '/api/invites', '/api/me']),
    );
    for (final r in routes) {
      expect(server, contains(' $r'), reason: r);
    }
    expect(server, contains('"/proxy/{id}/'));
  });
}
