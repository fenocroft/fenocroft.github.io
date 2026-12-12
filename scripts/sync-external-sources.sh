#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
mkdir -p data
scratch=$(mktemp -d "$root/.sync.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

source_tree=${FENO_AGENT_CHECKOUT:-$scratch/agent}
if [[ -z ${FENO_AGENT_CHECKOUT:-} ]]; then
    # Git negotiates the source repository's object format independently of Pages.
    git clone --config protocol.version=2 --no-tags --depth 1 --filter=blob:none --no-checkout \
        --branch "${FENO_AGENT_REF:-main}" \
        "${FENO_AGENT_URL:-https://github.com/fenocroft/feno-agent.git}" "$source_tree"
    # Prefer the post-cutover layout. Before cutover, docs/ contains engineering
    # references and only site/content/docs has the Zola section.
    docs_path=docs
    if ! git -C "$source_tree" cat-file -e HEAD:docs/_index.md 2>/dev/null; then
        docs_path=site/content/docs
    fi
    git -C "$source_tree" sparse-checkout set "$docs_path"
    git -C "$source_tree" checkout --detach HEAD
fi

docs="$source_tree/docs"
if [[ ! -f $docs/_index.md ]]; then
    docs="$source_tree/site/content/docs"
fi
test -s "$docs/_index.md"
mkdir "$scratch/docs"
# Only publish site Markdown; docs/ also holds engineering material and sample configs.
for page in "$docs"/*.md; do
    if [[ $(head -n 1 -- "$page") == '+++' ]]; then
        cp -- "$page" "$scratch/docs/"
    fi
done
test -s "$scratch/docs/_index.md"

catalog_url=${FENO_CATALOG_URL:-https://raw.githubusercontent.com/fenocroft/feno-plugins/main/dist/index.json}
status=$(curl --silent --show-error --location --retry 3 --max-time 60 \
    --write-out '%{http_code}' --output "$scratch/plugins.json" "$catalog_url")
case "$status" in
    200|000)
        if [[ $status == 000 && $catalog_url != file://* ]]; then
            echo "Expected an HTTP response from $catalog_url" >&2
            exit 1
        fi
        ;;
    404)
        if [[ ${FENO_REQUIRE_CATALOG:-false} == true ]]; then
            echo "Required catalog missing at $catalog_url" >&2
            exit 1
        fi
        echo 'Catalog has not been published; using an empty catalog.'
        printf '{"schema_version":1,"plugins":[]}\n' > "$scratch/plugins.json"
        ;;
    *)
        echo "Catalog fetch returned HTTP $status from $catalog_url" >&2
        exit 1
        ;;
esac

jq -e '
    .schema_version == 1 and (.plugins | type == "array") and
    all(.plugins[];
        (.id | type == "string") and (.name | type == "string") and
        (.description | type == "string") and
        (.tier == "official" or .tier == "verified" or .tier == "community"))
' "$scratch/plugins.json" >/dev/null

rm -rf -- content/docs
mv -- "$scratch/docs" content/docs
mv -- "$scratch/plugins.json" data/plugins.json
