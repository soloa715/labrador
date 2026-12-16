/// Contract tests: Labrador's integration code against the real apps.
///
/// Start the lab first (Docker): `tools/contract/up.sh`. Without it these
/// tests are skipped. CI runs them in the `contract` job.
@Tags(['contract'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/arr/arr_integration.dart';
import 'package:labrador/integrations/audiobookshelf/audiobookshelf.dart';
import 'package:labrador/integrations/bazarr/bazarr.dart';
import 'package:labrador/integrations/navidrome/navidrome.dart';
import 'package:labrador/integrations/nzbget/nzbget.dart';
import 'package:labrador/integrations/transmission/transmission.dart';
import 'package:labrador/integrations/arr/lidarr.dart';
import 'package:labrador/integrations/arr/radarr.dart';
import 'package:labrador/integrations/arr/sonarr.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/home_assistant/home_assistant.dart';
import 'package:labrador/integrations/integration.dart';
import 'package:labrador/integrations/jellyfin/jellyfin.dart';
import 'package:labrador/integrations/adguard/adguard.dart';
import 'package:labrador/integrations/docker/docker.dart';
import 'package:labrador/integrations/nextcloud/nextcloud.dart';
import 'package:labrador/integrations/pihole/pihole.dart';
import 'package:labrador/integrations/seerr/seerr.dart';
import 'package:labrador/integrations/portainer/portainer.dart';
import 'package:labrador/integrations/prowlarr/prowlarr.dart';
import 'package:labrador/integrations/qbittorrent/qbittorrent.dart';
import 'package:labrador/integrations/sabnzbd/sabnzbd.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/server/lab_server.dart';
import 'package:labrador/state/services.dart' as services;

Map<String, Object?>? _loadLab() {
  final f = File(
    Platform.environment['LABRADOR_CONTRACT_LAB'] ??
        '../tools/contract/lab.json',
  );
  if (!f.existsSync()) return null;
  return (jsonDecode(f.readAsStringSync()) as Map).cast();
}

final lab = _loadLab();
final String? skip = lab == null
    ? 'contract lab is not running (tools/contract/up.sh)'
    : null;

String url(String id) => (lab![id] as Map)['url'] as String;

ServiceApi apiFor(String id) {
  final s = lab![id] as Map;
  return services.apiFor(
    manifestFor(id),
    base: s['url'] as String,
    transport: HttpTransport(HttpClient.new),
    key: s['key'] as String?,
    username: s['username'] as String?,
  );
}

/// Metadata lookups need the internet (TheTVDB/TMDB via the arr's own
/// servers). CI has it; a sandbox may not.
Future<List<MediaHit>?> lookupOrNull(
  MediaManager m,
  ServiceApi api,
  String term,
) async {
  try {
    return await m.lookup(api, term);
  } on ApiException catch (e) {
    if (e.message.contains('resolve') ||
        e.message.contains('SkyHook') ||
        e.message.contains('radarr.video') ||
        e.message.contains('lidarr.audio')) {
      markTestSkipped('metadata servers unreachable: ${e.message}');
      return null;
    }
    rethrow;
  }
}

void arrContract(ArrIntegration arr, String term, String folder) {
  late ServiceApi api;
  setUp(() => api = apiFor(arr.id));

  test('dashboard numbers', () async {
    final m = await arr.dashboard(api);
    expect(m.map((e) => e.label), containsAll(['Downloading', 'Missing']));
    expect(int.parse(m.first.value), greaterThanOrEqualTo(0));
  });

  test('health, queue, calendar and library load', () async {
    await arr.client(api).health();
    final now = DateTime.now();
    await arr.upcoming(api, now, now.add(const Duration(days: 7)));
    await arr.queue(api);
    await arr.library(api);
    expect(await arr.missingCount(api), greaterThanOrEqualTo(0));
  });

  test('add choices list quality profiles and root folders', () async {
    final c = await arr.addChoices(api);
    expect(c.profiles.map((p) => p.name), contains('Any'));
    expect(c.folders.map((f) => f.id), contains(folder));
  });

  test('commands are accepted', () async {
    await arr.client(api).command('RssSync');
    await arr.client(api).command(arr.missingSearchCommand);
  });

  test('a rejected key says so', () async {
    final bad = ServiceApi(
      base: url(arr.id),
      transport: HttpTransport(HttpClient.new),
      headers: const {'X-Api-Key': 'wrong'},
    );
    await expectLater(
      arr.client(bad).health(),
      throwsA(isA<ApiException>().having((e) => e.unauthorized, '401', true)),
    );
  });

  test('look up and add a title', () async {
    final hits = await lookupOrNull(arr, api, term);
    if (hits == null) return;
    expect(hits, isNotEmpty);
    final hit = hits.firstWhere((h) => !h.inLibrary, orElse: () => hits.first);
    if (!hit.inLibrary) {
      final c = await arr.addChoices(api);
      await arr.add(
        api,
        hit,
        AddRequest(
          profileId: c.profiles.first.id as int,
          rootFolder: folder,
          searchNow: false,
        ),
      );
    }
    final lib = await arr.library(api);
    expect(lib.map((i) => i.title), contains(hit.title));
    final again = await arr.lookup(api, term);
    expect(again.firstWhere((h) => h.title == hit.title).inLibrary, isTrue);
  });
}

void main() {
  group('Sonarr', skip: skip, () {
    arrContract(SonarrIntegration(), 'The Expanse', '/tv');
  });

  group('Lidarr', skip: notInLab('lidarr'), () {
    arrContract(LidarrIntegration(), 'Daft Punk', '/music');
  });

  group('Radarr', skip: skip, () {
    arrContract(RadarrIntegration(), 'Big Buck Bunny', '/movies');
  });

  group('Prowlarr', skip: skip, () {
    late ProwlarrClient p;
    setUp(() => p = ProwlarrClient(apiFor('prowlarr')));

    test('indexers with status and stats', () async {
      final list = await p.indexers();
      final i = list.firstWhere((i) => i.name == 'Test Usenet');
      expect(i.enabled, isTrue);
      expect(i.protocol, 'usenet');
      expect(i.failing, isFalse);
    });

    test('test all passes', () async {
      expect(await p.testAll(), isEmpty);
    });

    test('search every indexer', () async {
      final r = await p.search('bunny');
      expect(r, isNotEmpty);
      expect(r.first.indexer, 'Test Usenet');
      expect(r.first.size, greaterThan(0));
    });

    test('grab without a download client explains why', () async {
      final r = (await p.search('bunny')).first;
      await expectLater(
        p.grab(r),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('Download client'),
          ),
        ),
      );
    });

    test('disable and enable an indexer', () async {
      final i = (await p.indexers()).firstWhere((i) => i.name == 'Test Usenet');
      await p.setEnabled(i.id, false);
      expect(
        (await p.indexers()).firstWhere((x) => x.id == i.id).enabled,
        isFalse,
      );
      await p.setEnabled(i.id, true);
      expect(
        (await p.indexers()).firstWhere((x) => x.id == i.id).enabled,
        isTrue,
      );
    });

    test('dashboard, health and apps', () async {
      final m = await ProwlarrIntegration().dashboard(apiFor('prowlarr'));
      expect(m.first.label, 'Indexers');
      expect(int.parse(m.first.value), greaterThanOrEqualTo(1));
      await p.health();
      expect(await p.applications(), isA<List<(String, String)>>());
    });
  });

  group('Jellyfin', skip: skip, () {
    late JellyfinClient j;
    setUp(() => j = JellyfinClient(apiFor('jellyfin')));

    test('library counts, libraries and recently added', () async {
      final n = await j.counts();
      expect(n['MovieCount'], 1);
      expect(n['SeriesCount'], 1);
      expect(
        (await j.libraries()).map((l) => l.$1),
        containsAll(['Movies', 'Shows']),
      );
      final latest = await j.latest();
      // With internet, Jellyfin renames items from TMDB metadata.
      expect(latest.map((l) => l.$1), contains(startsWith('Big Buck Bunny')));
      expect(latest.map((l) => l.$1), contains('Labrador Test Show'));
    });

    test('search the library', () async {
      final hits = await j.search('bunny');
      expect(hits.single.type, 'Movie');
      expect(hits.single.year, 2008);
    });

    test('server info and activity', () async {
      expect((await j.info()).str('Version'), isNotEmpty);
      expect(await j.activity(), isNotEmpty);
    });

    test('see a stream, pause it, stop it', () async {
      // Play the movie as the test user, like a TV client would.
      final c = HttpClient();
      addTearDown(c.close);
      const dev =
          'MediaBrowser Client="Labrador contract", Device="contract-test", DeviceId="labrador-contract-test", Version="1"';
      Future<Map<String, Object?>> post(
        String path,
        Object body, {
        String? token,
      }) async {
        final rq = await c.postUrl(Uri.parse('${url('jellyfin')}$path'));
        rq.headers.set(
          'Authorization',
          token == null ? dev : '$dev, Token="$token"',
        );
        rq.headers.contentType = ContentType.json;
        rq.write(jsonEncode(body));
        final rs = await rq.close();
        final text = await rs.transform(utf8.decoder).join();
        expect(rs.statusCode, lessThan(300), reason: text);
        return text.isEmpty ? const {} : (jsonDecode(text) as Map).cast();
      }

      final auth = await post('/Users/AuthenticateByName', {
        'Username': 'labrador',
        'Pw': 'labrador-test',
      });
      final token = auth['AccessToken'] as String;
      await post('/Sessions/Capabilities/Full', {
        'PlayableMediaTypes': ['Video'],
        'SupportedCommands': ['DisplayMessage'],
        'SupportsMediaControl': true,
      }, token: token);
      final movie = (await apiFor('jellyfin').get(
        '/Items',
        query: {'Recursive': true, 'IncludeItemTypes': 'Movie'},
      )).asMap.list('Items').first.asMap.str('Id');
      await post('/Sessions/Playing', {
        'ItemId': movie,
        'PositionTicks': 600000000,
        'CanSeek': true,
      }, token: token);

      Iterable<JellyfinSession> mine(List<JellyfinSession> all) =>
          all.where((s) => s.playing && s.device == 'contract-test');
      final s = mine(await j.sessions()).single;
      expect(s.title, startsWith('Big Buck Bunny'));
      expect(s.user, 'labrador');
      expect(s.position, const Duration(minutes: 1));
      expect(s.runtime, const Duration(minutes: 10));
      expect(s.progress, closeTo(.1, .001));

      final metrics = await JellyfinIntegration().dashboard(apiFor('jellyfin'));
      expect(int.parse(metrics.first.value), greaterThanOrEqualTo(1));

      // The test client doesn't act on commands, but Jellyfin must accept them.
      await j.playState(s.id, 'Pause');
      await j.message(s.id, 'Hello from Labrador');

      await post('/Sessions/Playing/Stopped', {
        'ItemId': movie,
        'PositionTicks': 600000000,
      }, token: token);
      expect(mine(await j.sessions()), isEmpty);
    });
  });

  group('Home Assistant', skip: skip, () {
    late HomeAssistantClient ha;
    setUp(() => ha = HomeAssistantClient(apiFor('home-assistant')));

    Future<HaEntity> entity(String id) async =>
        (await ha.states()).firstWhere((e) => e.id == id);

    Future<void> waitFor(String id, String state) async {
      for (var i = 0; i < 20; i++) {
        if ((await entity(id)).state == state) return;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect((await entity(id)).state, state);
    }

    test('config and states', () async {
      final cfg = await ha.config();
      expect(cfg['location_name'], 'Labrador Test Home');
      final all = await ha.states();
      final light = all.firstWhere((e) => e.id == 'light.ceiling_lights');
      expect(light.name, 'Ceiling Lights');
      expect(light.domain, 'light');
      final temp = all.firstWhere(
        (e) =>
            e.domain == 'sensor' && e.attributes['unit_of_measurement'] == '°C',
      );
      expect(temp.stateText, endsWith('°C'));
    });

    test('toggle a light', () async {
      await ha.call('light', 'turn_off', 'light.ceiling_lights');
      await waitFor('light.ceiling_lights', 'off');
      await ha.call('light', 'turn_on', 'light.ceiling_lights');
      await waitFor('light.ceiling_lights', 'on');
    });

    test('lock and unlock', () async {
      await ha.call('lock', 'unlock', 'lock.front_door');
      await waitFor('lock.front_door', 'unlocked');
      await ha.call('lock', 'lock', 'lock.front_door');
      await waitFor('lock.front_door', 'locked');
    });

    test('run a script and activate a scene', () async {
      await ha.call('script', 'turn_on', 'script.movie_night');
      await waitFor('input_boolean.guest_mode', 'on');
      await ha.call('scene', 'turn_on', 'scene.bedtime');
      await waitFor('input_boolean.guest_mode', 'off');
    });

    test('cover and climate', () async {
      await ha.call('cover', 'close_cover', 'cover.hall_window');
      final c = await entity('climate.hvac');
      final t = (c.attributes['temperature'] as num) + 1;
      await ha.call('climate', 'set_temperature', 'climate.hvac', {
        'temperature': t,
      });
      for (var i = 0; i < 20; i++) {
        if ((await entity('climate.hvac')).attributes['temperature'] == t) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect((await entity('climate.hvac')).attributes['temperature'], t);
    });

    test('dashboard', () async {
      final m = await HomeAssistantIntegration().dashboard(
        apiFor('home-assistant'),
      );
      expect(m.first.label, 'Lights on');
      expect(m.last.label, 'Entities');
      expect(int.parse(m.last.value), greaterThan(50));
    });
  });

  downloadsContract();
  serversContract();
  blockersContract();
  moreAppsContract();
  musicAndBooksContract();
  serverContract();
}

String? notInLab(String id) =>
    skip ?? (lab?[id] == null ? '$id is not in this lab' : null);

void musicAndBooksContract() {
  group('Bazarr', skip: notInLab('bazarr'), () {
    test('counts, health and what is missing', () async {
      final c = BazarrClient(apiFor('bazarr'));
      final b = await c.badges();
      expect(b.containsKey('episodes'), isTrue);
      await c.health();
      expect((await c.episodes()).total, greaterThanOrEqualTo(0));
      expect((await c.movies()).total, greaterThanOrEqualTo(0));
      // The lab's Bazarr has no Sonarr or Radarr, so only its own
      // housekeeping tasks exist; running one of those must work.
      final tasks = await c.tasks();
      expect(tasks, contains('check_health'));
      expect(tasks, isNot(contains('wanted_search_missing_subtitles_series')));
      await c.runTask('check_health');
      final m = await BazarrIntegration().dashboard(apiFor('bazarr'));
      expect(m.first.label, 'Episodes missing subs');
    });
  });

  group('Navidrome', skip: notInLab('navidrome'), () {
    test(
      'signs in through the Subsonic API, scans, reads now playing',
      () async {
        final c = NavidromeClient(apiFor('navidrome'));
        final s = await c.scanStatus();
        expect(s.songs, greaterThanOrEqualTo(0));
        await c.startScan();
        expect(await c.nowPlaying(), isEmpty);
        await c.newestAlbums();
      },
    );

    test('a wrong password is reported as such', () async {
      final bad = services.apiFor(
        manifestFor('navidrome'),
        base: url('navidrome'),
        transport: HttpTransport(HttpClient.new),
        key: 'wrong',
        username: 'admin',
      );
      await expectLater(
        NavidromeClient(bad).scanStatus(),
        throwsA(isA<ApiException>().having((e) => e.unauthorized, '401', true)),
      );
    });
  });

  group('Audiobookshelf', skip: notInLab('audiobookshelf'), () {
    test('libraries with totals, listeners, and a scan', () async {
      final c = AudiobookshelfClient(apiFor('audiobookshelf'));
      final libs = await c.libraries();
      expect(libs.map((l) => l.name), contains('Audiobooks'));
      expect(await c.listening(), isEmpty);
      await c.scan(libs.first.id);
    });
  });
}

void moreAppsContract() {
  group('Nextcloud', skip: notInLab('nextcloud'), () {
    test('an admin sees server info and their quota', () async {
      final i = await NextcloudClient(apiFor('nextcloud')).info();
      expect(i.version, isNotNull);
      expect(i.maintenance, isFalse);
      expect(i.users, 1);
      // A fresh install whose admin never opened the web UI has no files
      // yet, so only check the number was read.
      expect(i.files, greaterThanOrEqualTo(0));
      expect(i.quotaUsed, isNotNull);
      final m = await NextcloudIntegration().dashboard(apiFor('nextcloud'));
      expect(m.map((e) => e.label), contains('Files'));
    });
  });

  group('Seerr', skip: notInLab('seerr'), () {
    test('searches with spaces, requests a movie and lists it', () async {
      final c = SeerrClient(apiFor('seerr'));
      final List<SeerrHit> hits;
      try {
        hits = await c.search('Big Buck Bunny');
      } on ApiException catch (e) {
        if (e.status >= 500) {
          markTestSkipped('TMDB unreachable: ${e.message}');
          return;
        }
        rethrow;
      }
      final bbb = hits.firstWhere((h) => h.tmdbId == 10378);
      expect(bbb.kind, MediaKind.movie);
      if (bbb.state == null) await c.request(bbb);
      final reqs = await c.requests();
      final r = reqs.firstWhere((r) => r.tmdbId == 10378);
      expect(r.title, 'Big Buck Bunny');
      expect(r.status, isNot(RequestStatus.pending)); // admins auto-approve
      expect((await c.counts()).total, greaterThanOrEqualTo(1));
    });
  });
}

void blockersContract() {
  for (final (AdBlocker b, String id, String name) in [
    (PiholeIntegration(), 'pihole', 'Pi-hole'),
    (AdGuardIntegration(), 'adguard-home', 'AdGuard Home'),
  ]) {
    group(
      name,
      skip: skip ?? (lab?[id] == null ? 'not in this lab' : null),
      () {
        test('signs in, reads today’s numbers, pauses and resumes', () async {
          final api = apiFor(id);
          var s = await b.blocker(api);
          expect(s.blocking, isTrue);
          expect(s.queries, greaterThanOrEqualTo(0));
          await b.setBlocking(api, false, pauseFor: const Duration(minutes: 5));
          s = await b.blocker(api);
          expect(s.blocking, isFalse);
          expect(s.resumesIn, isNotNull);
          expect(s.resumesIn!.inSeconds, inInclusiveRange(200, 300));
          await b.setBlocking(api, true);
          expect((await b.blocker(api)).blocking, isTrue);
          final m = await (b as Integration).dashboard(api);
          expect(m.first.value, 'On');
        });

        test('a wrong password is reported as such', () async {
          final m = manifestFor(id);
          final api = services.apiFor(
            m,
            base: url(id),
            transport: HttpTransport(HttpClient.new),
            key: 'wrong',
            username: (lab![id] as Map)['username'] as String?,
          );
          await expectLater(
            b.blocker(api),
            throwsA(
              isA<ApiException>().having(
                (e) => e.unauthorized,
                'unauthorized',
                isTrue,
              ),
            ),
          );
        });
      },
    );
  }
}

void downloadsContract() {
  /// Waits until [check] passes on the client's state (they apply
  /// changes asynchronously).
  Future<DownloadState> settle(
    DownloadClient c,
    ServiceApi api,
    bool Function(DownloadState) check,
  ) async {
    late DownloadState s;
    for (var i = 0; i < 40; i++) {
      s = await c.downloads(api);
      if (check(s)) return s;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return s;
  }

  group('qBittorrent', skip: skip, () {
    final qb = QbittorrentIntegration();
    late ServiceApi api;
    setUp(() => api = apiFor('qbittorrent'));

    test('signs in and lists the torrent', () async {
      expect(await QbitClient(api).version(), startsWith('v'));
      final s = await qb.downloads(api);
      final t = s.items.singleWhere((t) => t.name.contains('Big Buck Bunny'));
      expect(t.id, hasLength(40));
    });

    test('a wrong password is reported as such', () async {
      final bad = services.apiFor(
        manifestFor('qbittorrent'),
        base: url('qbittorrent'),
        transport: HttpTransport(HttpClient.new),
        key: 'wrong',
        username: 'admin',
      );
      await expectLater(
        qb.downloads(bad),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('user name or password'),
          ),
        ),
      );
    });

    test('signs in again when the session expires', () async {
      await qb.downloads(api);
      api.session['cookie'] = 'QBT_SID_8080=expired';
      expect((await qb.downloads(api)).items, isNotEmpty);
    });

    test('pause and resume one, then all', () async {
      final t = (await qb.downloads(api)).items.first;
      await qb.pause(api, t);
      expect(
        (await settle(qb, api, (s) => s.items.first.paused)).items.first.paused,
        isTrue,
      );
      await qb.resume(api, t);
      expect(
        (await settle(
          qb,
          api,
          (s) => !s.items.first.paused,
        )).items.first.paused,
        isFalse,
      );
      await qb.pauseAll(api);
      expect((await settle(qb, api, (s) => s.paused)).paused, isTrue);
      await qb.resumeAll(api);
      expect((await settle(qb, api, (s) => !s.paused)).paused, isFalse);
    });

    test('speed limit', () async {
      await qb.setLimit(api, 2 * 1024 * 1024);
      expect((await qb.downloads(api)).limit, 2 * 1024 * 1024);
      await qb.setLimit(api, null);
      expect((await qb.downloads(api)).limit, isNull);
    });

    test('dashboard', () async {
      final m = await qb.dashboard(api);
      expect(m.map((e) => e.label), contains('Down'));
    });
  });

  group('Transmission', skip: skip, () {
    final tr = TransmissionIntegration();
    late ServiceApi api;
    setUp(() => api = apiFor('transmission'));

    test('shakes hands and lists the torrent', () async {
      final s = await tr.downloads(api);
      final t = s.items.singleWhere((t) => t.name.contains('Big'));
      expect(t.category, 'movies');
      expect(api.session['header:X-Transmission-Session-Id'], isNotEmpty);
    });

    test('a wrong password is reported', () async {
      final bad = services.apiFor(
        manifestFor('transmission'),
        base: url('transmission'),
        transport: HttpTransport(HttpClient.new),
        key: 'wrong',
        username: 'labrador',
      );
      await expectLater(
        tr.downloads(bad),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
    });

    test('pause and resume one, then all', () async {
      final t = (await tr.downloads(api)).items.first;
      await tr.pause(api, t);
      expect(
        (await settle(tr, api, (s) => s.items.first.paused)).items.first.paused,
        isTrue,
      );
      await tr.resume(api, t);
      expect(
        (await settle(
          tr,
          api,
          (s) => !s.items.first.paused,
        )).items.first.paused,
        isFalse,
      );
      await tr.pauseAll(api);
      expect((await settle(tr, api, (s) => s.paused)).paused, isTrue);
      await tr.resumeAll(api);
      expect((await settle(tr, api, (s) => !s.paused)).paused, isFalse);
    });

    test('speed limit', () async {
      await tr.setLimit(api, 2000000);
      expect((await tr.downloads(api)).limit, 2000000);
      await tr.setLimit(api, null);
      expect((await tr.downloads(api)).limit, isNull);
    });
  });

  group('NZBGet', skip: skip, () {
    final nz = NzbgetIntegration();
    late ServiceApi api;
    setUp(() => api = apiFor('nzbget'));

    test('lists the queued NZB', () async {
      final s = await nz.downloads(api);
      final i = s.items.singleWhere((i) => i.name.contains('Labrador test'));
      expect(i.category, 'tv');
      expect(i.size, greaterThan(0));
      expect(s.paused, isTrue, reason: 'up.sh pauses it: no news server');
    });

    test('pause and resume one; resume and pause all', () async {
      final i = (await nz.downloads(api)).items.first;
      await nz.pause(api, i);
      expect(
        (await settle(nz, api, (s) => s.items.first.paused)).items.first.paused,
        isTrue,
      );
      await nz.resume(api, i);
      expect(
        (await settle(
          nz,
          api,
          (s) => !s.items.first.paused,
        )).items.first.paused,
        isFalse,
      );
      await nz.resumeAll(api);
      expect((await settle(nz, api, (s) => !s.paused)).paused, isFalse);
      await nz.pauseAll(api);
      expect((await settle(nz, api, (s) => s.paused)).paused, isTrue);
    });

    test('speed limit', () async {
      await nz.setLimit(api, 2 * 1024 * 1024);
      expect((await nz.downloads(api)).limit, 2 * 1024 * 1024);
      await nz.setLimit(api, null);
      expect((await nz.downloads(api)).limit, isNull);
    });
  });

  group('SABnzbd', skip: skip, () {
    final sab = SabnzbdIntegration();
    late ServiceApi api;
    setUp(() => api = apiFor('sabnzbd'));

    test('lists the queued NZB', () async {
      final s = await sab.downloads(api);
      final job = s.items.firstWhere((j) => j.name.contains('Labrador test'));
      expect(job.id, isNotEmpty);
      expect(job.state, isNotEmpty);
    });

    test('a wrong API key is reported as such', () async {
      final bad = services.apiFor(
        manifestFor('sabnzbd'),
        base: url('sabnzbd'),
        transport: HttpTransport(HttpClient.new),
        key: 'wrong',
      );
      await expectLater(
        sab.downloads(bad),
        throwsA(
          isA<ApiException>().having((e) => e.unauthorized, 'auth', isTrue),
        ),
      );
    });

    test('pause and resume one, then all', () async {
      final j = (await sab.downloads(api)).items.first;
      await sab.pause(api, j);
      expect(
        (await settle(
          sab,
          api,
          (s) => s.items.first.paused,
        )).items.first.paused,
        isTrue,
      );
      await sab.resume(api, j);
      expect(
        (await settle(
          sab,
          api,
          (s) => !s.items.first.paused,
        )).items.first.paused,
        isFalse,
      );
      await sab.pauseAll(api);
      expect((await settle(sab, api, (s) => s.paused)).paused, isTrue);
      await sab.resumeAll(api);
      expect((await settle(sab, api, (s) => !s.paused)).paused, isFalse);
    });

    test('speed limit', () async {
      await sab.setLimit(api, 2 * 1024 * 1024);
      expect(
        (await settle(sab, api, (s) => s.limit != null)).limit,
        2 * 1024 * 1024,
      );
      await sab.setLimit(api, null);
      expect((await settle(sab, api, (s) => s.limit == null)).limit, isNull);
    });
  });
}

void serversContract() {
  Future<Workload> scratch(WorkloadHost h, ServiceApi api) async =>
      (await h.workloads(api)).singleWhere((w) => w.name.contains('scratch'));

  Future<Workload> settle(WorkloadHost h, ServiceApi api, bool running) async {
    late Workload w;
    for (var i = 0; i < 40; i++) {
      w = await scratch(h, api);
      if (w.running == running) return w;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return w;
  }

  Future<void> hostContract(WorkloadHost h, String id, String group) async {
    final api = apiFor(id);
    var w = await settle(h, api, true);
    expect(w.kind, WorkloadKind.container);
    expect(w.group, contains(group));
    expect(w.detail, contains('busybox')); // mirror.gcr.io/library/busybox
    expect(w.actions, contains(WorkloadAction.restart));
    expect(await h.logs(api, w), contains('labrador scratch up'));

    await h.act(api, w, WorkloadAction.restart);
    w = await settle(h, api, true);
    expect(w.running, isTrue);

    await h.act(api, w, WorkloadAction.stop);
    w = await settle(h, api, false);
    expect(w.running, isFalse);
    expect(w.actions, {WorkloadAction.start});

    await h.act(api, w, WorkloadAction.start);
    expect((await settle(h, api, true)).running, isTrue);
  }

  group('Docker', skip: skip, () {
    test('containers: logs, restart, stop, start', () async {
      await hostContract(DockerIntegration(), 'docker', 'labrador-contract');
    });

    test('dashboard', () async {
      final m = await DockerIntegration().dashboard(apiFor('docker'));
      expect(m.first.label, 'Running');
      expect(int.parse(m.first.value), greaterThanOrEqualTo(10));
    });
  });

  group('Portainer', skip: skip, () {
    test('environments', () async {
      final envs = await PortainerClient(apiFor('portainer')).environments();
      expect(envs.single.name, 'local');
      expect(envs.single.docker, isTrue);
      expect(envs.single.up, isTrue);
    });

    test(
      'containers through the environment: logs, restart, stop, start',
      () async {
        await hostContract(PortainerIntegration(), 'portainer', 'local');
      },
    );

    test('a wrong API key is reported as such', () async {
      final bad = services.apiFor(
        manifestFor('portainer'),
        base: url('portainer'),
        transport: HttpTransport(HttpClient.new),
        key: 'ptr_wrong',
      );
      await expectLater(
        PortainerIntegration().workloads(bad),
        throwsA(
          isA<ApiException>().having((e) => e.unauthorized, 'auth', isTrue),
        ),
      );
    });
  });
}

/// A real labrador-server between the app code and the real apps: the
/// admin shares the lab, a member uses it without any keys.
void serverContract() {
  group('Labrador server', skip: skip ?? lab?['labrador-server'] == null, () {
    late LabServerClient admin;
    late String memberToken, viewerToken;
    final ids = [
      'sonarr',
      'jellyfin',
      'home-assistant',
      'qbittorrent',
      'sabnzbd',
      'transmission',
      'nzbget',
      'docker',
      'pihole',
      'adguard-home',
      'nextcloud',
      'navidrome',
      if (lab?['seerr'] != null) 'seerr',
      if (lab?['audiobookshelf'] != null) 'audiobookshelf',
    ];
    String serverUrl() => (lab!['labrador-server'] as Map)['url'] as String;

    ServiceApi via(String id, String token) => ServiceApi(
      base: '${serverUrl()}/proxy/$id',
      transport: HttpTransport(HttpClient.new),
      headers: {labTokenHeader: token},
      username: 'ignored',
    );

    setUpAll(() async {
      final t = HttpTransport(HttpClient.new);
      final s = (lab!['labrador-server'] as Map);
      final c = LabServerClient(serverUrl(), t);
      expect((await c.info()).needsSetup, isTrue);
      final (adminToken, me, _) = await c.enter(
        s['setupCode'] as String,
        'contract admin',
        setup: true,
      );
      expect(me.role, 'admin');
      admin = LabServerClient(serverUrl(), t, token: adminToken);
      final services = [
        for (final id in ids)
          ServiceInstance(
            id: id,
            integrationId: id,
            name: manifestFor(id).name,
            addresses: [ServiceAddress(url(id))],
            options: {
              if ((lab![id] as Map)['username'] case final String u)
                'username': u,
            },
          ),
      ];
      final creds = <String, Map<String, Object?>>{};
      for (final s in services) {
        final cred = serverCredentials(
          manifestFor(s.id),
          (lab![s.id] as Map)['key'] as String?,
          username: s.options['username'] as String?,
        );
        if (cred != null) creds[s.id] = cred;
      }
      await admin.publish(services, creds);
      Future<String> join(String role) async {
        final inv = await admin.createInvite(role: role);
        final (tok, m, name) = await LabServerClient(
          serverUrl(),
          t,
        ).enter(inv.code!, 'contract $role', setup: false);
        expect(m.role, role);
        expect(name, 'Contract lab');
        return tok;
      }

      memberToken = await join('member');
      viewerToken = await join('viewer');
    });

    test('members get every service, and no keys', () async {
      final member = LabServerClient(
        serverUrl(),
        HttpTransport(HttpClient.new),
        token: memberToken,
      );
      final got = await member.services();
      // The lab's own Docker socket is mounted too (tools/contract/up.sh).
      expect(got.map((s) => s.id), [...ids, 'labrador-docker']);
      expect(got.every((s) => s.shared), isTrue);
      final raw = await member.api.send('GET', '/api/services');
      for (final id in ids) {
        final key = (lab![id] as Map)['key'] as String?;
        if (key != null) expect(raw.body, isNot(contains(key)));
      }
    });

    test('Sonarr, Jellyfin and Home Assistant through the server', () async {
      final m = await SonarrIntegration().dashboard(via('sonarr', memberToken));
      expect(m.map((e) => e.label), contains('Missing'));
      final n = await JellyfinClient(via('jellyfin', memberToken)).counts();
      expect(n['MovieCount'], 1);
      final h = await HomeAssistantIntegration().dashboard(
        via('home-assistant', memberToken),
      );
      expect(h.first.label, 'Lights on');
    });

    test('qBittorrent signs in through the server with its password', () async {
      final s = await QbittorrentIntegration().downloads(
        via('qbittorrent', memberToken),
      );
      expect(s.items, isNotEmpty);
    });

    test('Transmission and NZBGet through the server', () async {
      final t = await TransmissionIntegration().downloads(
        via('transmission', memberToken),
      );
      expect(t.items, isNotEmpty);
      final n = await NzbgetIntegration().downloads(via('nzbget', memberToken));
      expect(n.items, isNotEmpty);
    });

    test('SABnzbd key in the URL, and Docker, through the server', () async {
      final s = await SabnzbdIntegration().downloads(
        via('sabnzbd', memberToken),
      );
      expect(s.items, isNotEmpty);
      final w = await DockerIntegration().workloads(via('docker', memberToken));
      expect(w.map((e) => e.name), contains('labrador-contract-scratch-1'));
    });

    test('Pi-hole signs in, and AdGuard Home uses its password, through the server', () async {
      final p = await PiholeIntegration().blocker(via('pihole', viewerToken));
      expect(p.blocking, isTrue);
      final a = await AdGuardIntegration().blocker(
        via('adguard-home', viewerToken),
      );
      expect(a.blocking, isTrue);
      await expectLater(
        PiholeIntegration().setBlocking(via('pihole', viewerToken), false),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
    });

    test(
      'Nextcloud, and Seerr search with spaces, through the server',
      () async {
        final n = await NextcloudClient(via('nextcloud', memberToken)).info();
        expect(n.users, 1);
        if (lab?['seerr'] == null) return;
        final c = SeerrClient(via('seerr', memberToken));
        expect((await c.counts()).total, greaterThanOrEqualTo(0));
        try {
          expect(await c.search('Big Buck Bunny'), isNotEmpty);
        } on ApiException catch (e) {
          if (e.status < 500) rethrow; // 400 would mean the query was mangled
        }
      },
    );

    test(
      'Navidrome signs in with its password in the query, through the server',
      () async {
        final c = NavidromeClient(via('navidrome', memberToken));
        expect((await c.scanStatus()).songs, greaterThanOrEqualTo(0));
        if (lab?['audiobookshelf'] == null) return;
        final a = AudiobookshelfClient(via('audiobookshelf', viewerToken));
        expect(await a.libraries(), isNotEmpty);
      },
    );

    test('a member can act; a viewer can only look', () async {
      final scratch = (await DockerIntegration().workloads(
        via('docker', memberToken),
      )).singleWhere((w) => w.name == 'labrador-contract-scratch-1');
      await DockerIntegration().act(
        via('docker', memberToken),
        scratch,
        WorkloadAction.restart,
      );
      expect(
        (await DockerIntegration().workloads(via('docker', viewerToken)))
            .length,
        greaterThan(5),
      );
      await expectLater(
        DockerIntegration().act(
          via('docker', viewerToken),
          scratch,
          WorkloadAction.restart,
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
    });

    test('the server\'s own Docker: containers, and only safe calls', () async {
      final docker = via('labrador-docker', memberToken);
      final w = await DockerIntegration().workloads(docker);
      final scratch = w.singleWhere(
        (e) => e.name == 'labrador-contract-scratch-1',
      );
      await DockerIntegration().act(docker, scratch, WorkloadAction.restart);
      expect(await DockerClient(docker).logs(scratch.id), isA<String>());
      await expectLater(
        DockerIntegration().act(
          via('labrador-docker', viewerToken),
          scratch,
          WorkloadAction.restart,
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
      for (final path in [
        '/containers/create',
        '/containers/${scratch.id}/exec',
        '/images/create',
      ]) {
        final r = await docker.send('POST', path);
        expect(r.status, 403, reason: path);
      }
    });

    test(
      'the server notices a service going down, and tells the feed',
      () async {
        final events = LabServerClient(
          serverUrl(),
          HttpTransport(HttpClient.new),
          token: memberToken,
        );
        final (_, last) = await events.events();
        await admin.publish(
          [
            ...await admin.services(),
            ServiceInstance(
              id: 'gone',
              integrationId: 'sonarr',
              name: 'Gone',
              addresses: const [ServiceAddress('http://127.0.0.1:9')],
            ),
          ].where((s) => s.id != 'labrador-docker').toList(),
          const {},
        );
        // Checked every 5 s in the lab; down after two misses.
        final deadline = DateTime.now().add(const Duration(seconds: 40));
        var seen = <String>[];
        var after = last;
        while (DateTime.now().isBefore(deadline) &&
            !seen.contains('Gone is down')) {
          final (list, l) = await events.events(
            after: after,
            wait: const Duration(seconds: 10),
          );
          after = l;
          seen = [...seen, for (final e in list) e.title];
        }
        expect(seen, contains('Gone is down'));
      },
    );

    test('a removed member is out at once', () async {
      final members = await admin.members();
      final viewer = members.singleWhere((m) => m.name == 'contract viewer');
      await admin.removeMember(viewer.id);
      await expectLater(
        Future.sync(
          () => SonarrIntegration().dashboard(via('sonarr', viewerToken)),
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
    });
  });
}
