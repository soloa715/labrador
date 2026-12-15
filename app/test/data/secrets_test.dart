import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';

void main() {
  ProcessResult ok(String out) => ProcessResult(0, 0, out, '');

  test(
    'no session bus: no keychain (the plugin would abort the app)',
    () async {
      expect(
        await linuxSecretServiceAvailable(
          environment: {},
          run: (_, _) async => fail('should not run'),
        ),
        isFalse,
      );
    },
  );

  const bus = {'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus'};

  test('busctl lists the Secret Service', () async {
    expect(
      await linuxSecretServiceAvailable(
        environment: bus,
        run: (_, _) async => ok('org.freedesktop.secrets 1234 gnome-keyring-d'),
      ),
      isTrue,
    );
    expect(
      await linuxSecretServiceAvailable(
        environment: bus,
        run: (_, _) async => ok('org.freedesktop.Notifications'),
      ),
      isFalse,
    );
  });

  test('falls back to gdbus, including activatable services', () async {
    Future<ProcessResult> run(String cmd, List<String> args) async {
      if (cmd == 'busctl') {
        throw const ProcessException('busctl', [], 'not found');
      }
      return ok(
        args.last.endsWith('ListActivatableNames')
            ? "(['org.freedesktop.secrets'],)"
            : "(['org.freedesktop.DBus'],)",
      );
    }

    expect(
      await linuxSecretServiceAvailable(environment: bus, run: run),
      isTrue,
    );
  });

  test('no tools: no keychain', () async {
    expect(
      await linuxSecretServiceAvailable(
        environment: bus,
        run: (c, a) async => throw ProcessException(c, a, 'not found'),
      ),
      isFalse,
    );
  });
}
