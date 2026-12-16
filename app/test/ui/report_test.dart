import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/ui/settings.dart';
import 'package:labrador/update/updater.dart' show appVersion;

void main() {
  test('report link opens the bug form with this build filled in', () {
    final u = reportUri();
    expect(
      u.toString(),
      startsWith('https://github.com/soloa715/labrador/issues/new?'),
    );
    expect(u.queryParameters['template'], 'bug.yml');
    expect(u.queryParameters['version'], appVersion);
    expect(u.queryParameters['platform'], isNotEmpty);
    // The form's fields have these ids, so GitHub fills them in.
    final form = File('../.github/ISSUE_TEMPLATE/bug.yml').readAsStringSync();
    expect(form, contains('id: version'));
    expect(form, contains('id: platform'));
  });
}
