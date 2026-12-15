#!/usr/bin/env bash
# Starts real Sonarr, Radarr, Prowlarr, Jellyfin and Home Assistant in
# Docker, sets them up (Jellyfin wizard, libraries and a playing session;
# Home Assistant onboarding with the demo platform) and writes their
# addresses and keys to tools/contract/lab.json for the contract tests:
#
#   tools/contract/up.sh
#   (cd app && flutter test test/contract)
#   tools/contract/down.sh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p media/tv media/movies ha
cp ha.yaml ha/configuration.yaml
docker compose up -d --quiet-pull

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
wait_for http://127.0.0.1:9696/ping
wait_for http://127.0.0.1:8096/System/Info/Public
wait_for http://127.0.0.1:8123/manifest.json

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
for _ in $(seq 1 60); do
  [ "$(curl -fsS "$J/Items/Counts" -H "$U" | json '["MovieCount"]')" = "1" ] && break
  sleep 2
done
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

cat > lab.json <<JSON
{
  "sonarr": {"url": "http://127.0.0.1:8989", "key": "50a0000000000000000000000000000a"},
  "radarr": {"url": "http://127.0.0.1:7878", "key": "7ad0000000000000000000000000000a"},
  "prowlarr": {"url": "http://127.0.0.1:9696", "key": "9a0000000000000000000000000000aa"},
  "jellyfin": {"url": "$J", "key": "$JKEY"},
  "home-assistant": {"url": "$H", "key": "$HTOK"}
}
JSON
echo "contract lab is up: tools/contract/lab.json"
