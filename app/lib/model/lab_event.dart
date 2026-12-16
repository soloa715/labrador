import '../integrations/api.dart';

/// What a notification can be about. Names match the Labrador server's.
enum EventKind {
  down('Service down'),
  up('Service back up'),
  imported('New episodes and movies'),
  downloaded('Downloads finished'),
  failed('Downloads failed'),
  test('Test');

  const EventKind(this.label);
  final String label;

  static const choosable = [down, up, imported, downloaded, failed];

  static EventKind? parse(String s) => values.asNameMap()[s];
}

/// Something the Labrador server noticed.
class LabEvent {
  const LabEvent({
    required this.id,
    required this.time,
    required this.kind,
    required this.title,
    this.body = '',
    this.service,
    this.serviceName,
  });

  factory LabEvent.fromJson(Map<String, Object?> j) => LabEvent(
    id: j.integer('id'),
    time: j.date('time') ?? DateTime.now(),
    kind: EventKind.parse(j.str('kind')) ?? EventKind.test,
    title: j.str('title'),
    body: j.str('body'),
    service: j['service'] as String?,
    serviceName: j['serviceName'] as String?,
  );

  final int id;
  final DateTime time;
  final EventKind kind;
  final String title, body;
  final String? service, serviceName;
}

/// A server-wide notification target an admin sets up.
class LabNotifier {
  const LabNotifier({
    required this.type,
    required this.url,
    this.token = '',
    this.kinds = const {},
  });

  factory LabNotifier.fromJson(Map<String, Object?> j) => LabNotifier(
    type: j.str('type', 'ntfy'),
    url: j.str('url'),
    token: j.str('token'),
    kinds: {for (final k in j.list('kinds')) ?EventKind.parse('$k')},
  );

  /// ntfy, gotify or webhook.
  final String type;
  final String url, token;

  /// Empty: everything.
  final Set<EventKind> kinds;

  static const types = {
    'ntfy': 'ntfy topic',
    'gotify': 'Gotify',
    'webhook': 'Webhook (JSON)',
  };

  Map<String, Object?> toJson() => {
    'type': type,
    'url': url,
    if (token.isNotEmpty) 'token': token,
    if (kinds.isNotEmpty) 'kinds': [for (final k in kinds) k.name],
  };
}
