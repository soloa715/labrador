#!/usr/bin/env bash
# Starts real Sonarr, Radarr, Prowlarr, Jellyfin, Home Assistant,
# qBittorrent, SABnzbd, Docker (through a socket proxy) and Portainer in
# Docker, sets them up (Jellyfin wizard, libraries and a playing session;
# Home Assistant onboarding with the demo platform; a torrent and an NZB in
# the download queues; Portainer's admin and API key) and writes their
# addresses and keys to tools/contract/lab.json for the contract tests:
#
#   tools/contract/up.sh
#   (cd app && flutter test test/contract)
#   tools/contract/down.sh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p media/tv media/movies media/music media/audiobooks ha
cp ha.yaml ha/configuration.yaml
# Registries rate-limit busy CI runners now and then (429). `up` only
# pulls images it lacks, so each retry asks for less.
for try in 1 2 3 4 5; do
  docker compose up -d --quiet-pull && break
  [ "$try" = 5 ] && exit 1
  echo "pull failed (try $try); waiting $((try * 30)) s" >&2
  sleep $((try * 30))
done

wait_for() { # url
  for _ in $(seq 1 120); do
    curl -fsS -o /dev/null "$1" 2>/dev/null && return 0
    sleep 2
  done
  echo "timed out waiting for $1" >&2
  docker compose logs --tail 50 >&2
  return 1
}
json() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }

wait_for http://127.0.0.1:8989/ping
wait_for http://127.0.0.1:7878/ping
wait_for http://127.0.0.1:8686/ping
wait_for http://127.0.0.1:9696/ping
wait_for http://127.0.0.1:8096/System/Info/Public
wait_for http://127.0.0.1:8123/manifest.json
wait_for http://127.0.0.1:8080/
wait_for http://127.0.0.1:8085/
wait_for http://127.0.0.1:2375/_ping
wait_for http://127.0.0.1:9000/api/system/status

# A ten-minute test video, as a movie and as an episode.
docker compose exec -T jellyfin sh -c '
  set -e
  m="/media/movies/Big Buck Bunny (2008)"; t="/media/tv/Labrador Test Show/Season 01"
  mkdir -p "$m" "$t"; chmod -R 777 /media
  [ -f "$m/Big Buck Bunny (2008).mkv" ] || /usr/lib/jellyfin-ffmpeg/ffmpeg -loglevel error -y \
    -f lavfi -i testsrc=duration=600:size=320x240:rate=10 -c:v libx264 -preset ultrafast \
    "$m/Big Buck Bunny (2008).mkv"
  cp -n "$m/Big Buck Bunny (2008).mkv" "$t/Labrador Test Show - S01E01 - Pilot.mkv"'

# Jellyfin: finish the wizard, make an API key, add libraries, start
# playing the movie so there is a session to look at.
J=http://127.0.0.1:8096
CT='Content-Type: application/json'
DEV='Client="Labrador contract", Device="ci", DeviceId="labrador-ci", Version="1"'
if [ "$(curl -fsS $J/System/Info/Public | json '["StartupWizardCompleted"]')" = "False" ]; then
  curl -fsS -XPOST $J/Startup/Configuration -H "$CT" -d '{"UICulture":"en-US","MetadataCountryCode":"US","PreferredMetadataLanguage":"en"}'
  curl -fsS $J/Startup/User >/dev/null
  curl -fsS -XPOST $J/Startup/User -H "$CT" -d '{"Name":"labrador","Password":"labrador-test"}'
  curl -fsS -XPOST $J/Startup/Complete
fi
TOK=$(curl -fsS -XPOST $J/Users/AuthenticateByName -H "$CT" -H "Authorization: MediaBrowser $DEV" \
  -d '{"Username":"labrador","Pw":"labrador-test"}' | json '["AccessToken"]')
U="Authorization: MediaBrowser $DEV, Token=\"$TOK\""
if [ "$(curl -fsS "$J/Auth/Keys" -H "$U" | json '["TotalRecordCount"]')" = "0" ]; then
  curl -fsS -XPOST "$J/Auth/Keys?app=Labrador" -H "$U"
fi
JKEY=$(curl -fsS "$J/Auth/Keys" -H "$U" | json '["Items"][0]["AccessToken"]')
if [ "$(curl -fsS "$J/Library/VirtualFolders" -H "$U" | json '.__len__()')" = "0" ]; then
  curl -fsS -XPOST "$J/Library/VirtualFolders?name=Movies&collectionType=movies&paths=%2Fmedia%2Fmovies&refreshLibrary=true" -H "$U" -H "$CT" -d '{"LibraryOptions":{}}'
  curl -fsS -XPOST "$J/Library/VirtualFolders?name=Shows&collectionType=tvshows&paths=%2Fmedia%2Ftv&refreshLibrary=true" -H "$U" -H "$CT" -d '{"LibraryOptions":{}}'
fi
# Both libraries scanned. A library added while the first-run scan is still
# going can be skipped, so ask for another scan now and then.
for i in $(seq 1 90); do
  C=$(curl -fsS "$J/Items/Counts" -H "$U")
  [ "$(echo "$C" | json '["MovieCount"]')/$(echo "$C" | json '["SeriesCount"]')" = "1/1" ] && break
  [ $((i % 10)) = 1 ] && curl -fsS -XPOST "$J/Library/Refresh" -H "$U"
  sleep 2
done
if [ "$(echo "$C" | json '["MovieCount"]')" = "0" ]; then
  echo "Jellyfin found no movie: $C" >&2
  curl -fsS "$J/Library/VirtualFolders" -H "$U" >&2
  docker compose logs --tail 80 jellyfin >&2
  exit 1
fi
MOVIE=$(curl -fsS "$J/Items?Recursive=true&IncludeItemTypes=Movie" -H "$U" | json '["Items"][0]["Id"]')
curl -fsS -XPOST $J/Sessions/Capabilities/Full -H "$U" -H "$CT" \
  -d '{"PlayableMediaTypes":["Video"],"SupportedCommands":["DisplayMessage"],"SupportsMediaControl":true}'
curl -fsS -XPOST $J/Sessions/Playing -H "$U" -H "$CT" \
  -d "{\"ItemId\":\"$MOVIE\",\"PositionTicks\":600000000,\"CanSeek\":true}"

# Sonarr and Radarr: root folders. Prowlarr: the fake Newznab indexer.
ARR() { curl -fsS "$@" -H "$CT"; }
SK='X-Api-Key: 50a0000000000000000000000000000a'
RK='X-Api-Key: 7ad0000000000000000000000000000a'
PK='X-Api-Key: 9a0000000000000000000000000000aa'
[ "$(ARR http://127.0.0.1:8989/api/v3/rootfolder -H "$SK")" = "[]" ] &&
  ARR -XPOST http://127.0.0.1:8989/api/v3/rootfolder -H "$SK" -d '{"path":"/tv"}' >/dev/null
[ "$(ARR http://127.0.0.1:7878/api/v3/rootfolder -H "$RK")" = "[]" ] &&
  ARR -XPOST http://127.0.0.1:7878/api/v3/rootfolder -H "$RK" -d '{"path":"/movies"}' >/dev/null
LK='X-Api-Key: 11d0000000000000000000000000000a'
# Lidarr's root folder names its default quality and metadata profiles.
[ "$(ARR http://127.0.0.1:8686/api/v1/rootfolder -H "$LK")" = "[]" ] &&
  ARR -XPOST http://127.0.0.1:8686/api/v1/rootfolder -H "$LK" \
    -d '{"name":"Music","path":"/music","defaultQualityProfileId":1,"defaultMetadataProfileId":1,"defaultMonitorOption":"all","defaultNewItemMonitorOption":"all"}' >/dev/null
if [ "$(ARR http://127.0.0.1:9696/api/v1/indexer -H "$PK")" = "[]" ]; then
  ARR http://127.0.0.1:9696/api/v1/indexer/schema -H "$PK" | python3 -c '
import json, sys
s = [i for i in json.load(sys.stdin) if i["name"] == "Generic Newznab"][0]
s.update(name="Test Usenet", enable=True, appProfileId=1)
for f in s["fields"]:
    if f["name"] == "baseUrl": f["value"] = "http://fake-indexer:8080"
    if f["name"] == "apiKey": f["value"] = "x"
print(json.dumps(s))' | ARR -XPOST http://127.0.0.1:9696/api/v1/indexer -H "$PK" -d @- >/dev/null
fi

# Home Assistant: onboarding gives an access token (valid 30 minutes).
H=http://127.0.0.1:8123
CID=http://labrador.test/
if curl -fsS $H/api/onboarding | grep -q '"step":"user","done":false'; then
  CODE=$(curl -fsS -XPOST $H/api/onboarding/users -H "$CT" \
    -d "{\"client_id\":\"$CID\",\"name\":\"Labrador\",\"username\":\"labrador\",\"password\":\"labrador-test\",\"language\":\"en\"}" \
    | json '["auth_code"]')
else
  FLOW=$(curl -fsS -XPOST $H/auth/login_flow -H "$CT" \
    -d "{\"client_id\":\"$CID\",\"handler\":[\"homeassistant\",null],\"redirect_uri\":\"$CID\"}" | json '["flow_id"]')
  CODE=$(curl -fsS -XPOST $H/auth/login_flow/$FLOW -H "$CT" \
    -d "{\"client_id\":\"$CID\",\"username\":\"labrador\",\"password\":\"labrador-test\"}" | json '["result"]')
fi
HTOK=$(curl -fsS -XPOST $H/auth/token -d "grant_type=authorization_code&code=$CODE&client_id=$CID" | json '["access_token"]')
for _ in $(seq 1 60); do
  curl -fsS $H/api/states -H "Authorization: Bearer $HTOK" | grep -q light.ceiling_lights && break
  sleep 2
done

# qBittorrent: replace the temporary password from the log with ours, then
# add a torrent. Its hash matches nothing, so it never finds peers and sits
# fetching metadata, with or without internet (a real torrent would start
# downloading in CI and change state under the tests).
Q=http://127.0.0.1:8080
QJ=$(mktemp)
# 4.x answers 200 "Ok.", 5.x 204; both set a session cookie.
qlogin() { curl -fsS -o /dev/null -c "$QJ" -H "Referer: $Q" $Q/api/v2/auth/login \
  --data-urlencode username=admin --data-urlencode "password=$1" && grep -q SID "$QJ"; }
if ! qlogin labrador-test; then
  for _ in $(seq 1 30); do
    TMP=$(docker compose logs qbittorrent 2>/dev/null | grep -o 'temporary password is provided for this session: [^ ]*' | tail -1 | awk '{print $NF}')
    [ -n "$TMP" ] && break
    sleep 2
  done
  qlogin "$TMP"
  curl -fsS -b "$QJ" -H "Referer: $Q" $Q/api/v2/app/setPreferences \
    --data-urlencode 'json={"web_ui_password":"labrador-test"}'
  qlogin labrador-test
fi
if [ "$(curl -fsS -b "$QJ" -H "Referer: $Q" $Q/api/v2/torrents/info)" = "[]" ]; then
  curl -fsS -b "$QJ" -H "Referer: $Q" $Q/api/v2/torrents/add \
    --data-urlencode 'urls=magnet:?xt=urn:btih:1abe1ad0c0ffee000000000000000000000c0de0&dn=Big+Buck+Bunny' \
    --data-urlencode category=movies >/dev/null
fi
rm -f "$QJ"

# SABnzbd: its API key is in its config; queue the test NZB (no news
# server here, so it waits in the queue).
S=http://127.0.0.1:8085
for _ in $(seq 1 30); do
  SKEY=$(docker compose exec -T sabnzbd sh -c "grep -m1 '^api_key' /config/sabnzbd.ini" 2>/dev/null | awk '{print $3}' | tr -d '\r')
  [ -n "$SKEY" ] && break
  sleep 2
done
curl -fsS "$S/api?mode=set_config&section=misc&keyword=bandwidth_max&value=100M&output=json&apikey=$SKEY" >/dev/null
if [ "$(curl -fsS "$S/api?mode=queue&output=json&apikey=$SKEY" | json '["queue"]["noofslots_total"]')" = "0" ]; then
  curl -fsS "$S/api?mode=addfile&output=json&apikey=$SKEY&nzbname=Labrador+test+download" -F name=@test.nzb >/dev/null
fi

# Transmission: a torrent that never finds peers, like qBittorrent's.
T=http://127.0.0.1:9091
wait_for_code() { # url code
  for _ in $(seq 1 60); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' -u labrador:labrador-test "$1")" = "$2" ] && return 0
    sleep 2
  done
  echo "timed out waiting for $1" >&2; return 1
}
wait_for_code $T/transmission/rpc 409
TSID=$(curl -s -u labrador:labrador-test -D - -o /dev/null $T/transmission/rpc | grep -i '^x-transmission-session-id' | awk '{print $2}' | tr -d '\r')
trpc() { curl -fsS -u labrador:labrador-test -H "X-Transmission-Session-Id: $TSID" $T/transmission/rpc -d "$1"; }
if [ "$(trpc '{"method":"torrent-get","arguments":{"fields":["id"]}}' | json '["arguments"]["torrents"].__len__()')" = "0" ]; then
  trpc '{"method":"torrent-add","arguments":{"filename":"magnet:?xt=urn:btih:1abe1ad0c0ffee000000000000000000000c0de0&dn=Big+Buck+Bunny","labels":["movies"]}}' >/dev/null
fi

# NZBGet: paused (no news server), with the test NZB queued.
N=http://127.0.0.1:6789/jsonrpc
for _ in $(seq 1 60); do curl -fsS -o /dev/null -u nzbget:labrador-test $N -d '{"method":"version","params":[],"id":1}' && break; sleep 2; done
nrpc() { curl -fsS -u nzbget:labrador-test $N -d "$1"; }
nrpc '{"method":"pausedownload","params":[],"id":1}' >/dev/null
if [ "$(nrpc '{"method":"listgroups","params":[0],"id":1}' | json '["result"].__len__()')" = "0" ]; then
  nrpc "{\"method\":\"append\",\"params\":[\"Labrador test download.nzb\",\"$(base64 -w0 test.nzb)\",\"tv\",0,false,false,\"\",0,\"SCORE\",[]],\"id\":1}" >/dev/null
fi

# Portainer: the first admin needs the setup token from its log; then an
# environment for the local Docker and an API key.
P=http://127.0.0.1:9000
if ! curl -fsS -o /dev/null $P/api/users/admin/check; then
  for _ in $(seq 1 30); do
    ST=$(docker compose logs portainer 2>/dev/null | grep -o 'setup_token=[0-9a-f]*' | tail -1 | cut -d= -f2)
    [ -n "$ST" ] && break
    sleep 2
  done
  curl -fsS -XPOST $P/api/users/admin/init -H "$CT" -H "X-Setup-Token: $ST" \
    -d '{"Username":"admin","Password":"labrador-test-pw"}' >/dev/null
fi
JWT=$(curl -fsS -XPOST $P/api/auth -H "$CT" -d '{"Username":"admin","Password":"labrador-test-pw"}' | json '["jwt"]')
if [ "$(curl -fsS $P/api/endpoints -H "Authorization: Bearer $JWT")" = "[]" ]; then
  curl -fsS -XPOST $P/api/endpoints -H "Authorization: Bearer $JWT" \
    -F Name=local -F EndpointCreationType=1 >/dev/null
fi
PKEY=$(curl -fsS -XPOST $P/api/users/1/tokens -H "Authorization: Bearer $JWT" -H "$CT" \
  -d '{"description":"labrador","password":"labrador-test-pw"}' | json '["rawAPIKey"]')
for _ in $(seq 1 30); do
  curl -fsS $P/api/endpoints -H "X-API-Key: $PKEY" | grep -q '"RunningContainerCount"' && break
  sleep 2
done

# Pi-hole: the password is set from the environment.
wait_for http://127.0.0.1:8053/admin/

# AdGuard Home: finish its first-run setup with a user and password.
AG=http://127.0.0.1:3003
wait_for $AG/
if curl -fsS $AG/control/install/get_addresses >/dev/null 2>&1; then
  curl -fsS -XPOST $AG/control/install/configure -H "$CT" -d '{
    "web": {"ip": "0.0.0.0", "port": 3000},
    "dns": {"ip": "0.0.0.0", "port": 53},
    "username": "admin", "password": "labrador-test"}' >/dev/null
  wait_for_auth() { for _ in $(seq 1 30); do curl -fsS -u admin:labrador-test $AG/control/status >/dev/null && return; sleep 1; done; }
  wait_for_auth
fi

# Nextcloud: installs itself with the admin from the environment (slow).
NC=http://127.0.0.1:8090
for _ in $(seq 1 90); do
  curl -fsS $NC/status.php 2>/dev/null | grep -q '"installed":true' && break
  sleep 3
done

# Seerr: first-run setup signs in with the lab's Jellyfin user, which
# makes it Seerr's admin; then read its API key.
SE=http://127.0.0.1:5055
wait_for $SE/api/v1/status
SJ=$(mktemp)
if curl -fsS -c "$SJ" -XPOST $SE/api/v1/auth/jellyfin -H "$CT" -d '{
    "username": "labrador", "password": "labrador-test", "email": "lab@example.com",
    "hostname": "jellyfin", "port": 8096, "useSsl": false, "urlBase": "", "serverType": 2}' >/dev/null; then
  curl -fsS -b "$SJ" -XPOST $SE/api/v1/settings/initialize >/dev/null || true
  SEKEY=$(curl -fsS -b "$SJ" $SE/api/v1/settings/main | json '["apiKey"]')
else
  echo "warning: Seerr setup failed; its contract tests will be skipped" >&2
  curl -sS -XPOST $SE/api/v1/auth/jellyfin -H "$CT" -d '{"username":"labrador","password":"labrador-test","email":"lab@example.com","hostname":"jellyfin","port":8096,"useSsl":false,"urlBase":"","serverType":2}' >&2 || true
  SEKEY=
fi
rm -f "$SJ"
SELINE=
[ -n "$SEKEY" ] && SELINE="\"seerr\": {\"url\": \"$SE\", \"key\": \"$SEKEY\"},"

# Bazarr: its API key is generated on first start, in its config file.
BZ=http://127.0.0.1:6767
BZKEY=
for _ in $(seq 1 60); do
  BZKEY=$(docker compose exec -T bazarr sh -c 'cat /config/config/config.yaml 2>/dev/null' |
    awk '/^auth:/{a=1;next} a&&/^[^ ]/{a=0} a&&$1=="apikey:"{print $2; exit}' | tr -d "'\"") || true
  [ -n "$BZKEY" ] && curl -fsS -o /dev/null "$BZ/api/system/status" -H "X-API-KEY: $BZKEY" 2>/dev/null && break
  BZKEY=; sleep 2
done
[ -z "$BZKEY" ] && echo "warning: no Bazarr API key; its contract tests will be skipped" >&2
BZLINE=
[ -n "$BZKEY" ] && BZLINE="\"bazarr\": {\"url\": \"$BZ\", \"key\": \"$BZKEY\"},"

# Navidrome: the first user, made through its first-run endpoint, is admin.
ND=http://127.0.0.1:4533
wait_for $ND/ping
curl -fsS -XPOST $ND/auth/createAdmin -H "$CT" \
  -d '{"username":"admin","password":"labrador-test"}' >/dev/null 2>&1 || true

# Audiobookshelf: root user, an API key for it, and a book library.
AB=http://127.0.0.1:13378
wait_for $AB/healthcheck
ABKEY=
curl -fsS -XPOST $AB/init -H "$CT" -d '{"newRoot":{"username":"root","password":"labrador-test"}}' >/dev/null 2>&1 || true
ABLOGIN=$(curl -fsS -XPOST $AB/login -H "$CT" -d '{"username":"root","password":"labrador-test"}' || true)
if [ -n "$ABLOGIN" ]; then
  ABTOK=$(echo "$ABLOGIN" | python3 -c 'import json,sys; u=json.load(sys.stdin)["user"]; print(u.get("accessToken") or u["token"])')
  ABUID=$(echo "$ABLOGIN" | json '["user"]["id"]')
  ABKEY=$(curl -fsS -XPOST $AB/api/api-keys -H "Authorization: Bearer $ABTOK" -H "$CT" \
    -d "{\"name\":\"labrador\",\"userId\":\"$ABUID\",\"isActive\":true}" | json '["apiKey"]["apiKey"]' || true)
  [ "$(curl -fsS $AB/api/libraries -H "Authorization: Bearer $ABTOK" | json '["libraries"].__len__()')" = 0 ] &&
    curl -fsS -XPOST $AB/api/libraries -H "Authorization: Bearer $ABTOK" -H "$CT" \
      -d '{"name":"Audiobooks","folders":[{"fullPath":"/audiobooks"}],"mediaType":"book"}' >/dev/null
fi
[ -z "$ABKEY" ] && echo "warning: no Audiobookshelf API key; its contract tests will be skipped" >&2
ABLINE=
[ -n "$ABKEY" ] && ABLINE="\"audiobookshelf\": {\"url\": \"$AB\", \"key\": \"$ABKEY\"},"

# Labrador server: the real binary on this machine, fresh each time.
LS=http://127.0.0.1:8470
[ -f labrador-server.pid ] && kill "$(cat labrador-server.pid)" 2>/dev/null || true
rm -rf server-data
(cd ../../core && go build -tags ts_omit_logtail -o ../tools/contract/labrador-server ./cmd/labrador-server)
LABRADOR_SETUP_CODE=TEST-SETU-PCOD nohup ./labrador-server -data server-data -listen 127.0.0.1:8470 -name "Contract lab" \
  -docker /var/run/docker.sock -watch 5s \
  > labrador-server.log 2>&1 &
echo $! > labrador-server.pid
wait_for $LS/api/info

cat > lab.json <<JSON
{
  "sonarr": {"url": "http://127.0.0.1:8989", "key": "50a0000000000000000000000000000a"},
  "radarr": {"url": "http://127.0.0.1:7878", "key": "7ad0000000000000000000000000000a"},
  "lidarr": {"url": "http://127.0.0.1:8686", "key": "11d0000000000000000000000000000a"},
  "prowlarr": {"url": "http://127.0.0.1:9696", "key": "9a0000000000000000000000000000aa"},
  "jellyfin": {"url": "$J", "key": "$JKEY"},
  "home-assistant": {"url": "$H", "key": "$HTOK"},
  "qbittorrent": {"url": "$Q", "key": "labrador-test", "username": "admin"},
  "sabnzbd": {"url": "$S", "key": "$SKEY"},
  "transmission": {"url": "$T", "key": "labrador-test", "username": "labrador"},
  "nzbget": {"url": "http://127.0.0.1:6789", "key": "labrador-test", "username": "nzbget"},
  "docker": {"url": "http://127.0.0.1:2375"},
  "portainer": {"url": "$P", "key": "$PKEY"},
  "pihole": {"url": "http://127.0.0.1:8053", "key": "labrador-test"},
  "adguard-home": {"url": "$AG", "key": "labrador-test", "username": "admin"},
  "nextcloud": {"url": "$NC", "key": "labrador-test", "username": "admin"},
$SELINE
$BZLINE
$ABLINE
  "navidrome": {"url": "$ND", "key": "labrador-test", "username": "admin"},
  "labrador-server": {"url": "$LS", "setupCode": "TEST-SETU-PCOD"}
}
JSON
# Scryer, Beszel, Komodo and Proxmox Backup Server, added to lab.json.
python3 up_servers.py
echo "contract lab is up: tools/contract/lab.json"
