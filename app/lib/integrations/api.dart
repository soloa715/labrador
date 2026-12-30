import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../net/http.dart' show joinUrl;

/// One HTTP request an integration makes to a service.
class ApiRequest {
  const ApiRequest(
    this.method,
    this.url, {
    this.headers = const {},
    this.body,
    this.trustSelfSigned = false,
    this.timeout = const Duration(seconds: 15),
    this.context,
  });
  final String method;
  final Uri url;
  final Map<String, String> headers;

  /// JSON (or form) text; null for no body.
  final String? body;
  final bool trustSelfSigned;
  final Duration timeout;

  /// TLS context with a client certificate, for services behind mutual
  /// TLS; null for the default.
  final SecurityContext? context;

  @override
  String toString() => '$method $url';
}

class ApiResponse {
  const ApiResponse(
    this.status,
    this.body, {
    this.headers = const {},
    List<int>? bytes,
    // ignore: prefer_initializing_formals
  }) : _bytes = bytes;
  final int status;
  final String body;

  /// Header names in lower case; repeated headers joined with `, `, except
  /// `set-cookie`, joined with `\n`.
  final Map<String, String> headers;
  final List<int>? _bytes;

  /// The body as sent (Docker logs are binary frames).
  List<int> get bytes => _bytes ?? utf8.encode(body);
}

/// Sends requests. The app's transport goes through the lab connection
/// (labrador-core's loopback proxy); tests swap in a fake one.
abstract interface class Transport {
  Future<ApiResponse> send(ApiRequest r);
}

/// A transport that can also open WebSockets (not through a Labrador
/// server, which only relays requests).
abstract interface class SocketTransport implements Transport {
  Future<WebSocket> connect(
    Uri url, {
    Map<String, String> headers,
    bool trustSelfSigned,
  });
}

/// The real transport: a dart:io [HttpClient] from labrador-core, so
/// tailnet names, WireGuard addresses and public URLs all work.
class HttpTransport implements SocketTransport {
  HttpTransport(this.clients);
  final HttpClient Function({SecurityContext? context}) clients;

  /// Largest body read. Libraries of a few thousand items fit easily.
  static const maxBytes = 64 * 1024 * 1024;

  @override
  Future<WebSocket> connect(
    Uri url, {
    Map<String, String> headers = const {},
    bool trustSelfSigned = false,
  }) async {
    final client = clients();
    if (trustSelfSigned) client.badCertificateCallback = (_, _, _) => true;
    client.connectionTimeout = const Duration(seconds: 15);
    try {
      return await WebSocket.connect(
        '$url',
        headers: headers,
        customClient: client,
      ).timeout(const Duration(seconds: 15));
    } on Exception catch (e) {
      throw ApiException(
        0,
        e is HandshakeException
            ? 'Untrusted certificate at ${url.host}'
            : 'Couldn\'t connect to ${url.host}',
      );
    } finally {
      // Leaves the open socket alone; only idle connections go.
      client.close();
    }
  }

  @override
  Future<ApiResponse> send(ApiRequest r) async {
    final client = clients(context: r.context);
    if (r.trustSelfSigned) client.badCertificateCallback = (_, _, _) => true;
    client.connectionTimeout = r.timeout;
    try {
      final req = await client.openUrl(r.method, r.url).timeout(r.timeout);
      req.followRedirects = r.method == 'GET';
      r.headers.forEach(req.headers.set);
      if (r.body != null) {
        final bytes = utf8.encode(r.body!);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(r.timeout);
      final out = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(r.timeout)) {
        out.add(chunk);
        if (out.length > maxBytes) {
          throw const ApiException(0, 'Response too large');
        }
      }
      final h = <String, String>{};
      resp.headers.forEach(
        (k, v) => h[k.toLowerCase()] = v.join(k == 'set-cookie' ? '\n' : ', '),
      );
      final bytes = out.takeBytes();
      return ApiResponse(
        resp.statusCode,
        utf8.decode(bytes, allowMalformed: true),
        headers: h,
        bytes: bytes,
      );
    } on TimeoutException {
      throw ApiException(0, 'Timed out reaching ${r.url.host}');
    } on SocketException catch (e) {
      throw ApiException(0, e.osError?.message ?? e.message);
    } on HandshakeException catch (e) {
      final m = '${e.osError?.message ?? ''} ${e.message}'.toUpperCase();
      throw ApiException(
        0,
        r.context == null &&
                (m.contains('CERTIFICATE_REQUIRED') ||
                    m.contains('HANDSHAKE_FAILURE'))
            ? 'This address asks for a client certificate. Add one under the service\'s Public URL protection.'
            : m.contains('CERTIFICATE_VERIFY_FAILED')
            ? 'Untrusted certificate. Turn on "Trust self-signed certificate" for this service if you expect this.'
            : 'Secure connection failed: ${e.osError?.message ?? e.message}',
      );
    } on HttpException catch (e) {
      throw ApiException(
        0,
        r.url.scheme == 'https' && r.context == null
            ? '${e.message}. If this address asks for a client certificate, add one under the service\'s Public URL protection.'
            : e.message,
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// A request that failed: [status] is 0 when the service wasn't reached.
class ApiException implements Exception {
  const ApiException(this.status, this.message);
  final int status;
  final String message;

  bool get unauthorized => status == 401 || status == 403;

  @override
  String toString() => message;
}

/// Where a service's device token is kept.
class DeviceToken {
  const DeviceToken({required this.read, required this.write});
  final Future<String?> Function() read;
  final Future<void> Function(String token) write;

  static String keyFor(String serviceId) => 'service/$serviceId/device';
}

/// A service's API, at the address that last answered, with its
/// credential. Every integration talks to its service through this.
class ServiceApi {
  ServiceApi({
    required this.base,
    required this.transport,
    this.headers = const {},
    this.query = const {},
    this.trustSelfSigned = false,
    this.username,
    this.secret,
    this.context,
    this.device,
  });

  /// Base URL, e.g. `http://nas:8989`.
  final String base;
  final Transport transport;

  /// Credential headers and anything else every request carries.
  final Map<String, String> headers;

  /// Query parameters every request carries (SABnzbd's `apikey`).
  final Map<String, String> query;
  final bool trustSelfSigned;

  /// For services that sign in with a user name and password
  /// ([AuthKind.login]); their client exchanges these for a session.
  final String? username;
  final String? secret;

  /// Client certificate for a gated public URL (AccessGate).
  final SecurityContext? context;

  /// Keeps what a service hands out to recognise this device again
  /// (Synology, after a one-time code). Lives in the keychain; null for
  /// services used through a Labrador server.
  final DeviceToken? device;

  /// Per-API scratch space for a client's session (cookies, tokens). Lives
  /// as long as this API object: until the address or key changes.
  final Map<String, String> session = {};

  Uri uri(String path, [Map<String, Object?>? query]) {
    final u = joinUrl(base, path);
    // Keep a query written into the path exactly as encoded (Seerr wants
    // %20, which re-encoding would turn into +).
    if (this.query.isEmpty && (query == null || query.isEmpty)) return u;
    final q = <String, String>{
      ...this.query,
      ...u.queryParameters,
      if (query != null)
        for (final e in query.entries)
          if (e.value != null) e.key: '${e.value}',
    };
    return q.isEmpty ? u : u.replace(queryParameters: q);
  }

  /// [timeout] for calls the service answers by asking someone else
  /// (an arr's metadata lookups), which can take longer than usual.
  Future<Object?> get(
    String path, {
    Map<String, Object?>? query,
    Duration? timeout,
  }) => _call('GET', path, query: query, timeout: timeout);
  Future<Object?> post(
    String path, {
    Object? body,
    Map<String, Object?>? query,
  }) => _call('POST', path, body: body, query: query);
  Future<Object?> put(
    String path, {
    Object? body,
    Map<String, Object?>? query,
  }) => _call('PUT', path, body: body, query: query);
  Future<Object?> patch(String path, {Object? body}) =>
      _call('PATCH', path, body: body);
  Future<Object?> delete(String path, {Map<String, Object?>? query}) =>
      _call('DELETE', path, query: query);

  /// Runs a GraphQL [document] and returns its `data`. GraphQL reports
  /// errors with status 200, so those become an [ApiException] here.
  Future<Map<String, Object?>> graphql(
    String path,
    String document, [
    Map<String, Object?> variables = const {},
  ]) async {
    final r = (await post(
      path,
      body: {
        'query': document,
        if (variables.isNotEmpty) 'variables': variables,
      },
    )).asMap;
    final errors = r.list('errors');
    if (errors.isNotEmpty) {
      final m = errors.first.asMap.str('message', 'The query failed');
      // Scryer names the kind of error first: "validation: ...".
      throw ApiException(200, m.replaceFirst(RegExp(r'^[a-z_]+: '), ''));
    }
    return r.obj('data');
  }

  /// POSTs a URL-encoded form (qBittorrent).
  Future<Object?> postForm(
    String path,
    Map<String, String> form, {
    Map<String, Object?>? query,
  }) => _call(
    'POST',
    path,
    query: query,
    text: Uri(queryParameters: form).query,
    contentType: 'application/x-www-form-urlencoded',
  );

  /// GETs the raw body (Docker's log stream).
  Future<List<int>> getBytes(String path, {Map<String, Object?>? query}) async {
    var r = await send('GET', path, query: query);
    if ((r.status == 401 || r.status == 403) &&
        relogin != null &&
        await relogin!(this)) {
      r = await send('GET', path, query: query);
    }
    return check(r).bytes;
  }

  /// Sends a request and returns the response whatever its status.
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, Object?>? query,
    String? text,
    String? contentType,
    Map<String, String> extraHeaders = const {},
    Duration? timeout,
  }) => transport.send(
    ApiRequest(
      method,
      uri(path, query),
      headers: {
        'Accept': 'application/json',
        'Content-Type': ?contentType,
        ...headers,
        'Cookie': ?session['cookie'],
        // A session token a client keeps as a header (Pi-hole's sid).
        for (final e in session.entries)
          if (e.key.startsWith('header:')) e.key.substring(7): e.value,
        ...extraHeaders,
      },
      body: text,
      trustSelfSigned: trustSelfSigned,
      timeout: timeout ?? const Duration(seconds: 15),
      context: context,
    ),
  );

  /// Throws an [ApiException] for anything but 2xx.
  static ApiResponse check(ApiResponse r) {
    if (r.status < 200 || r.status >= 300) {
      throw ApiException(r.status, _errorText(r));
    }
    return r;
  }

  /// JSON if the body is JSON, the text otherwise, null when empty.
  static Object? decode(ApiResponse r) {
    if (r.body.trim().isEmpty) return null;
    try {
      return jsonDecode(r.body);
    } on FormatException {
      return r.body;
    }
  }

  /// Hook for clients with a session: called with a request that came back
  /// 401/403; return true after signing in again to retry it once.
  Future<bool> Function(ServiceApi api)? relogin;

  Future<Object?> _call(
    String method,
    String path, {
    Object? body,
    Map<String, Object?>? query,
    String? text,
    String? contentType,
    Duration? timeout,
  }) async {
    Future<ApiResponse> go() => send(
      method,
      path,
      query: query,
      timeout: timeout,
      text: text ?? (body == null ? null : jsonEncode(body)),
      contentType: contentType ?? (body == null ? null : 'application/json'),
    );
    var r = await go();
    if ((r.status == 401 || r.status == 403) &&
        relogin != null &&
        await relogin!(this)) {
      r = await go();
    }
    return decode(check(r));
  }

  static String _errorText(ApiResponse r) {
    String? msg;
    try {
      final j = jsonDecode(r.body);
      if (j is Map) {
        final errors = j['errors'];
        msg =
            (j['message'] ??
                    j['Message'] ??
                    j['title'] ??
                    j['error'] ??
                    // Pterodactyl: {errors: [{code, status, detail}]}
                    (errors is List && errors.firstOrNull is Map
                        ? (errors.first as Map)['detail']
                        : null))
                ?.toString();
      } else if (j is List && j.isNotEmpty && j.first is Map) {
        // arr validation errors: [{propertyName, errorMessage}]
        msg = (j.first as Map)['errorMessage']?.toString();
      }
    } on FormatException {
      final t = r.body.trim();
      if (t.isNotEmpty && t.length < 300 && !t.startsWith('<')) msg = t;
    }
    final prefix = switch (r.status) {
      401 || 403 => 'The service rejected the API key',
      404 => 'Not found on this server (is the app up to date?)',
      _ => 'HTTP ${r.status}',
    };
    return msg == null || msg.isEmpty ? prefix : '$prefix: $msg';
  }
}

/// Reading helpers for decoded JSON.
extension JsonRead on Object? {
  Map<String, Object?> get asMap =>
      this is Map ? (this as Map).cast<String, Object?>() : const {};
  List<Object?> get asList => this is List ? this as List<Object?> : const [];
}

extension JsonMap on Map<String, Object?> {
  String str(String k, [String fallback = '']) =>
      this[k]?.toString() ?? fallback;
  String? strOrNull(String k) => this[k]?.toString();
  int integer(String k, [int fallback = 0]) => switch (this[k]) {
    final int v => v,
    final num v => v.toInt(),
    final String v => int.tryParse(v) ?? fallback,
    _ => fallback,
  };
  double number(String k, [double fallback = 0]) => switch (this[k]) {
    final num v => v.toDouble(),
    final String v => double.tryParse(v) ?? fallback,
    _ => fallback,
  };
  bool boolean(String k, [bool fallback = false]) =>
      this[k] is bool ? this[k] as bool : fallback;
  DateTime? date(String k) {
    final v = this[k];
    if (v is! String || v.startsWith('0001-')) return null;
    return DateTime.tryParse(v)?.toLocal();
  }

  Map<String, Object?> obj(String k) => this[k].asMap;
  List<Object?> list(String k) => this[k].asList;
}

/// Runs requests side by side; fails with the first error (not a
/// ParallelWaitError), so screens can show the service's own message.
Future<(A, B)> both<A, B>(Future<A> a, Future<B> b) async {
  final r = await Future.wait<Object?>([a, b]);
  return (r[0] as A, r[1] as B);
}

Future<(A, B, C)> all3<A, B, C>(Future<A> a, Future<B> b, Future<C> c) async {
  final r = await Future.wait<Object?>([a, b, c]);
  return (r[0] as A, r[1] as B, r[2] as C);
}
