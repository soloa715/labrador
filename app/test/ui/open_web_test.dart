import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/ui/open_web.dart';

void main() {
  const fwd = 'http://127.0.0.1:41234/?labrador_token=abc';

  test('plain address opens the web path at the root', () {
    expect(
      webTabUrl(fwd, 'http://nas:8989', '/'),
      'http://127.0.0.1:41234/?labrador_token=abc',
    );
    expect(
      webTabUrl(fwd, 'http://nas:8096/', '/web'),
      'http://127.0.0.1:41234/web?labrador_token=abc',
    );
  });

  test('a reverse proxy subpath is kept', () {
    expect(
      webTabUrl(fwd, 'https://lab.example.com/sonarr', '/'),
      'http://127.0.0.1:41234/sonarr/?labrador_token=abc',
    );
    expect(
      webTabUrl(fwd, 'https://lab.example.com/jellyfin/', '/web'),
      'http://127.0.0.1:41234/jellyfin/web?labrador_token=abc',
    );
  });
}
