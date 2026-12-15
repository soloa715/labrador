import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/model/service.dart';

void main() {
  test('address kind guesses', () {
    expect(ServiceAddress.guessKind('http://nas:8989'), AddressKind.tunnel);
    expect(
      ServiceAddress.guessKind('http://sonarr.tail1234.ts.net:8989'),
      AddressKind.tunnel,
    );
    expect(ServiceAddress.guessKind('http://100.101.5.6'), AddressKind.tunnel);
    expect(
      ServiceAddress.guessKind('http://192.168.1.10:8096'),
      AddressKind.lan,
    );
    expect(ServiceAddress.guessKind('http://10.8.0.1:8096'), AddressKind.lan);
    expect(ServiceAddress.guessKind('http://nas.local'), AddressKind.lan);
    expect(
      ServiceAddress.guessKind('https://jellyfin.example.com'),
      AddressKind.public,
    );
  });

  test('config round-trips through JSON without secrets', () {
    final s = ServiceInstance.create(
      integrationId: 'sonarr',
      name: 'Sonarr',
      addresses: const [
        ServiceAddress('http://192.168.1.5:8989', kind: AddressKind.lan),
        ServiceAddress('http://nas:8989'),
      ],
    );
    final cfg = AppConfig(
      onboarded: true,
      theme: ThemePref.light,
      connection: const ConnectionSettings(
        tailnetEnabled: true,
        controlUrl: 'https://hs.example.com',
        hostname: 'labrador-linux',
      ),
      services: [s],
    );
    final back = AppConfig.fromJson(cfg.toJson());
    expect(back.onboarded, isTrue);
    expect(back.theme, ThemePref.light);
    expect(back.connection.controlUrl, 'https://hs.example.com');
    expect(back.services.single.id, s.id);
    expect(back.services.single.addresses, s.addresses);
    expect(cfg.toJson().toString(), isNot(contains('credential')));
    expect(s.secretKey, 'service/${s.id}/credential');
  });

  test('unknown fields and kinds fall back safely', () {
    final c = AppConfig.fromJson({
      'services': [
        {
          'id': 'x',
          'addresses': [
            {'url': 'http://a', 'kind': '?'},
          ],
        },
      ],
      'theme': 'neon',
    });
    expect(c.services.single.integrationId, 'web');
    expect(c.services.single.addresses.single.kind, AddressKind.tunnel);
    expect(c.theme, ThemePref.dark);
  });
}
