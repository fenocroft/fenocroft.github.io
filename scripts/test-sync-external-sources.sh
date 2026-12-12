#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
work=$(mktemp -d)
server_pid=''
cleanup() {
    if [[ -n $server_pid ]]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT

fixture="file://$root/scripts/fixtures/plugins.json"
FENO_CATALOG_URL="$fixture" bash scripts/sync-external-sources.sh
mkdir -p "$work/legacy/site/content" "$work/current" "$work/http"
cp -r content/docs "$work/legacy/site/content/docs"
cp -r content/docs "$work/current/docs"
printf '# engineering notes\n' > "$work/current/docs/SPEC.md"

python3 - "$work" <<'PY' &
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys

work = Path(sys.argv[1])
with ThreadingHTTPServer(
    ("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=work / "http")
) as server:
    (work / "port").write_text(str(server.server_port))
    server.serve_forever()
PY
server_pid=$!
for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -s $work/port ]] || break
    kill -0 "$server_pid"
    sleep 0.05
done
missing="http://127.0.0.1:$(cat "$work/port")/missing"

FENO_AGENT_CHECKOUT="$work/legacy" FENO_CATALOG_URL="$missing" bash scripts/sync-external-sources.sh
diff -qr "$work/legacy/site/content/docs" content/docs
jq -e '.schema_version == 1 and .plugins == []' data/plugins.json
zola build
grep -q 'No plugins have been published yet.' public/plugins/index.html
if FENO_AGENT_CHECKOUT="$work/legacy" FENO_CATALOG_URL="$missing" FENO_REQUIRE_CATALOG=true \
    bash scripts/sync-external-sources.sh; then
    echo 'Sync accepted a missing required catalog' >&2
    exit 1
fi

FENO_AGENT_CHECKOUT="$work/current" FENO_CATALOG_URL="$fixture" bash scripts/sync-external-sources.sh
diff -qr "$work/legacy/site/content/docs" content/docs
cmp scripts/fixtures/plugins.json data/plugins.json
zola build
zola check
for tier in official verified community; do
    grep -q "data-plugin-tier=\"$tier\"" public/plugins/index.html
done
grep -q 'Roles: tools' public/plugins/index.html
