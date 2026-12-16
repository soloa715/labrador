/// An invite as one link: `labrador://join?server=…&code=…`, optionally
/// with the server's tailnet address so the device signs in to Tailscale
/// (or Headscale) on joining and reaches the server away from home.
class InviteLink {
  const InviteLink({
    required this.server,
    required this.code,
    this.tailnet,
    this.control,
    this.authKey,
  });

  static const scheme = 'labrador';

  /// The server's usual address.
  final String server;
  final String code;

  /// The server's address on its tailnet.
  final String? tailnet;

  /// Headscale's URL; null means Tailscale.
  final String? control;

  /// A pre-auth key that joins the tailnet without signing in.
  final String? authKey;

  Uri toUri() => Uri(
    scheme: scheme,
    host: 'join',
    queryParameters: {
      'server': server,
      'code': code,
      'tailnet': ?tailnet,
      'control': ?control,
      'key': ?authKey,
    },
  );

  @override
  String toString() => toUri().toString();

  /// Finds an invite link in [text] (a pasted message, or the link
  /// itself); null if there is none.
  static InviteLink? find(String text) {
    final m = RegExp(
      r'labrador://join\?\S+',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;
    return parse(Uri.tryParse(m[0]!));
  }

  static InviteLink? parse(Uri? u) {
    if (u == null || u.scheme.toLowerCase() != scheme || u.host != 'join') {
      return null;
    }
    final q = u.queryParameters;
    String? opt(String k) => (q[k] ?? '').trim().isEmpty ? null : q[k]!.trim();
    final server = opt('server'), code = opt('code');
    if (server == null || code == null) return null;
    return InviteLink(
      server: server,
      code: code,
      tailnet: opt('tailnet'),
      control: opt('control'),
      authKey: opt('key'),
    );
  }
}
