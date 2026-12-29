#!/bin/sh
# Lists the LiveSync devices known to the CouchDB database (run on the Docker host).
# Reads the milestone document LiveSync keeps in the database: device name,
# platform, version, last sync session start and whether the device accepted the
# current database configuration. A device reinstalled or reset gets a new
# entry; old entries are harmless ("Forget device record" in LiveSync removes them).
#
#   scripts/livesync-appareils.sh                (database "obsidian", container aisidian-couchdb-1)
#   COUCHDB_DATABASE=x COUCHDB_CONTAINER=y scripts/livesync-appareils.sh
set -eu
db=${COUCHDB_DATABASE:-obsidian}
container=${COUCHDB_CONTAINER:-aisidian-couchdb-1}
user=${COUCHDB_ADMIN_USER:-admin}
command -v python3 >/dev/null || { echo "python3 est requis" >&2; exit 1; }

printf 'Mot de passe admin CouchDB (%s) : ' "$user"
stty -echo 2>/dev/null || true
read -r pass
stty echo 2>/dev/null || true
echo

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
# The password goes through stdin: never on a command line (ps, shell history).
# The redirect to $tmp is meant to run as the calling user, who owns the file.
# shellcheck disable=SC2024
printf '%s' "$pass" | sudo docker exec -i -e U="$user" -e D="$db" "$container" \
  sh -c 'P=$(cat); curl -s -u "$U:$P" "http://127.0.0.1:5984/$D/_local/obsydian_livesync_milestone"' > "$tmp"
[ -s "$tmp" ] || { echo "Pas de réponse de CouchDB (conteneur $container démarré ?)" >&2; exit 1; }

python3 - "$tmp" <<'EOF'
import json, sys, datetime
d = json.load(open(sys.argv[1]))
if "error" in d:
    sys.exit(f"Erreur CouchDB : {d}")
acc = set(d.get("accepted_nodes", []))
rows = sorted(d.get("node_info", {}).items(), key=lambda kv: kv[1].get("last_connected", 0), reverse=True)
print(f"{'Appareil':30}{'Plateforme':12}{'Version':10}{'Début de session':20}Config")
for node, i in rows:
    last = i.get("last_connected", 0)
    when = datetime.datetime.fromtimestamp(last / 1000).strftime("%Y-%m-%d %H:%M") if last else "?"
    name = (i.get("device_name") or "(sans nom)")[:29]
    plat = str(i.get("platform") or "?")[:11]
    ver = str(i.get("app_version") or "?")[:9]
    print(f"{name:30}{plat:12}{ver:10}{when:20}{'acceptée' if node in acc else 'NON acceptée'}")
print("\n« Début de session » = dernier démarrage de la synchronisation, pas la dernière activité.")
print("Version : Obsidian pour les appareils, livesync-cli pour le serveur (platform « server »).")
EOF
