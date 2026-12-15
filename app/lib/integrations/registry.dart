import 'arr/radarr.dart';
import 'arr/sonarr.dart';
import 'home_assistant/home_assistant.dart';
import 'integration.dart';
import 'jellyfin/jellyfin.dart';
import 'prowlarr/prowlarr.dart';

/// Every integration with code above L1. One instance each, for the
/// lifetime of the app (their data providers hang off these instances).
final List<Integration> integrations = [
  HomeAssistantIntegration(),
  JellyfinIntegration(),
  SonarrIntegration(),
  RadarrIntegration(),
  ProwlarrIntegration(),
];

final Map<String, Integration> _byId = {for (final i in integrations) i.id: i};

Integration? integrationFor(String id) => _byId[id];
