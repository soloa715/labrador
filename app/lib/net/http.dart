import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A small response, read whole (capped) so callers can match on it.
class LabResponse {
  LabResponse(this.status, this.headers, this.body, this.elapsed);
  final int status;
  final Map<String, String> headers;
  final String body;
  final Duration elapsed;

  String get title {
    final m = RegExp(
      r'<title[^>]*>([^<]*)</title>',
      caseSensitive: false,
    ).firstMatch(body);
    return m == null ? '' : _unescape(m[1]!.trim());
  }

  Object? json() {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"');
}

/// GETs [url] with [client] and returns the first [maxBytes] of the body.
/// Throws on network errors and timeouts.
Future<LabResponse> labGet(
  HttpClient client,
  Uri url, {
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 8),
  int maxBytes = 64 * 1024,
}) async {
  final sw = Stopwatch()..start();
  final req = await client.getUrl(url).timeout(timeout);
  req.followRedirects = true;
  req.maxRedirects = 5;
  headers.forEach(req.headers.set);
  final resp = await req.close().timeout(timeout);
  final bytes = <int>[];
  await for (final chunk in resp.timeout(timeout)) {
    bytes.addAll(chunk);
    if (bytes.length >= maxBytes) break;
  }
  final h = <String, String>{};
  resp.headers.forEach((k, v) => h[k] = v.join(', '));
  return LabResponse(
    resp.statusCode,
    h,
    utf8.decode(bytes.take(maxBytes).toList(), allowMalformed: true),
    sw.elapsed,
  );
}

/// Reads a dotted path (`a.b.c`) from decoded JSON.
Object? jsonPath(Object? j, String path) {
  Object? cur = j;
  for (final part in path.split('.')) {
    if (cur is Map) {
      cur = cur[part];
    } else {
      return null;
    }
  }
  return cur;
}

/// Joins a base URL and a path without doubling slashes.
Uri joinUrl(String base, String path) {
  final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  final p = path.startsWith('/') ? path : '/$path';
  return Uri.parse('$b$p');
}
