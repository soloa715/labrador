#!/usr/bin/env python3
"""The servers half of the contract lab: Scryer, Beszel, Komodo and Proxmox
Backup Server. Starts them, signs in, makes API keys and adds the apps to
lab.json. An app that can't be set up is left out with a warning, and its
contract tests are skipped.

All passwords here are for these throwaway containers only."""

import json
import os
import subprocess
import time
import urllib.error
import urllib.request

os.chdir(os.path.dirname(os.path.abspath(__file__)))
COMPOSE = ["docker", "compose", "-f", "compose.servers.yaml"]
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def http(url, body=None, headers=None):
    data = None if body is None else json.dumps(body).encode()
    r = urllib.request.Request(url, data, {"Content-Type": "application/json", **(headers or {})})
    with OPENER.open(r, timeout=15) as f:
        text = f.read().decode()
    try:
        return json.loads(text)
    except ValueError:
        return text


def wait(url, seconds=120):
    end = time.time() + seconds
    while True:
        try:
            return http(url)
        except (urllib.error.URLError, OSError):
            if time.time() > end:
                raise
            time.sleep(1)


def poll(what, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        if v := what():
            return v
        time.sleep(1)
    raise RuntimeError("timed out")


def scryer():
    base = "http://127.0.0.1:18080"
    first, password = "labrador-test-1", "labrador-test-2"
    wait(base + "/health/ready")

    def q(doc, variables=None, token=None):
        r = http(base + "/graphql", {"query": doc, "variables": variables or {}},
                 {"Authorization": "Bearer " + token} if token else {})
        if r.get("errors"):
            raise RuntimeError(r["errors"][0]["message"])
        return r["data"]

    def login(p):
        return q("mutation($i:LoginInput!){login(input:$i){token}}",
                 {"i": {"username": "admin", "password": p}})["login"]["token"]

    try:
        t = login(first)
        q("mutation($i:CompleteRequiredPasswordChangeInput!){completeRequiredPasswordChange(input:$i){token}}",
          {"i": {"password": password}}, t)
    except RuntimeError:
        pass  # changed by an earlier run
    t = login(password)
    key = q("mutation($i:CreateMyApiKeyInput!){createMyApiKey(input:$i){apiKey}}",
            {"i": {"label": "labrador"}}, t)["createMyApiKey"]["apiKey"]
    for i in ({"name": "Big Buck Bunny", "facet": "MOVIE", "year": 2008, "tmdbId": 10378},
              {"name": "Labrador Test Show", "facet": "SERIES", "tvdbId": "999999"}):
        try:
            q("mutation($i:AddTitleInput!){addTitle(input:$i){__typename}}",
              {"i": {**i, "monitored": True, "tags": []}}, key)
        except RuntimeError as e:
            print("note: Scryer addTitle:", e)
    return {"url": base, "key": key}


def beszel():
    base = "http://127.0.0.1:8091"
    wait(base + "/api/health")
    t = http(base + "/api/collections/users/auth-with-password",
             {"identity": "admin@example.com", "password": "labrador-test"})["token"]
    auth = {"Authorization": "Bearer " + t}
    r = http(base + "/api/beszel/api-keys", {"noExpiry": True}, auth)
    key = r.get("key") or r.get("token") or r.get("apiKey")
    token = http(base + "/api/beszel/universal-token", {"enable": 1}, auth)["token"]
    hub = http(base + "/api/beszel/info", headers=auth)["key"]
    subprocess.run(COMPOSE + ["--profile", "agent", "up", "-d", "beszel-agent"], check=True,
                   env={**os.environ, "BESZEL_TOKEN": token, "BESZEL_KEY": hub})
    systems = base + "/api/collections/systems/records"
    poll(lambda: any(s["status"] == "up" for s in http(systems, headers=auth)["items"]))
    return {"url": base, "key": key}


def komodo():
    base = "http://127.0.0.1:9120"
    wait(base + "/version")
    t = http(base + "/auth/login/LoginLocalUser",
             {"username": "admin", "password": "labrador-test"})["data"]["jwt"]
    r = http(base + "/auth/manage/CreateApiKey", {"name": "labrador", "expires": 0}, {"Authorization": t})
    auth = {"X-Api-Key": r["key"], "X-Api-Secret": r["secret"]}
    server = poll(lambda: next((s for s in http(base + "/read/ListServers", {}, auth)
                                if s["info"]["state"] == "Ok"), None))
    if not any(d["name"] == "labrador-lab-one" for d in http(base + "/read/ListDeployments", {}, auth)):
        http(base + "/write/CreateDeployment", {"name": "labrador-lab-one", "config": {
            "server_id": server["id"],
            "image": {"type": "Image", "params": {"image": "mirror.gcr.io/library/busybox:latest"}},
            "command": "sh -c 'echo hello labrador; sleep 3600'",
            "network": "bridge",
        }}, auth)
    return {"url": base, "username": r["key"], "key": r["secret"]}


def pbs():
    def x(script):
        return subprocess.run(COMPOSE + ["exec", "-T", "pbs", "sh", "-c", script],
                              check=True, capture_output=True, text=True).stdout

    def make():
        # Fails until the server inside has started.
        try:
            x("test -d /var/lib/main/.chunks || proxmox-backup-manager datastore create main /var/lib/main")
            return True
        except subprocess.CalledProcessError:
            return False

    poll(make)
    # Two finished backups, as far as the list of last backups can tell.
    x("cd /var/lib/main && for g in vm/100 host/webserver; do mkdir -p $g/2026-01-02T03:04:05Z && "
      "echo root@pam > $g/owner && printf x > $g/2026-01-02T03:04:05Z/index.json.blob; done; "
      "chown -R backup:backup vm host")
    # Checking them fails, which makes a failed job.
    x("proxmox-backup-manager verify main >/dev/null 2>&1 || true")
    x("proxmox-backup-manager user delete-token root@pam labrador >/dev/null 2>&1 || true")
    out = x("proxmox-backup-manager user generate-token root@pam labrador")
    secret = json.loads(out[out.index("{"):])["value"]
    x("proxmox-backup-manager acl update / Audit --auth-id 'root@pam!labrador'")
    return {"url": "https://127.0.0.1:8007", "username": "root@pam!labrador", "key": secret}


def main():
    for attempt in range(5):
        if subprocess.run(COMPOSE + ["pull", "--quiet"]).returncode == 0:
            break
        time.sleep(5 * (attempt + 1))
    subprocess.run(COMPOSE + ["up", "-d"], check=True)
    lab = json.load(open("lab.json")) if os.path.exists("lab.json") else {}
    for name, setup in {"scryer": scryer, "beszel": beszel, "komodo": komodo, "proxmox-backup": pbs}.items():
        try:
            lab[name] = setup()
            print(name, "is ready")
        except Exception as e:  # noqa: BLE001 - one broken app must not stop the lab
            print(f"warning: {name} could not be set up ({e!r}); its contract tests will be skipped")
    with open("lab.json", "w") as f:
        json.dump(lab, f, indent=2)


if __name__ == "__main__":
    main()
