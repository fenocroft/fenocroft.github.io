#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
mkdir -p data static/skills/v1/packages static/playbooks/v1/packages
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

fetch_catalog_json() {
    local url=$1 dest=$2 required=$3 empty_json=$4 label=$5 status
    status=$(curl --silent --show-error --location --retry 3 --max-time 60 \
        --write-out '%{http_code}' --output "$dest" "$url")
    case "$status" in
        200|000)
            if [[ $status == 000 && $url != file://* ]]; then
                echo "Expected an HTTP response from $url" >&2
                exit 1
            fi
            ;;
        404)
            if [[ $required == true ]]; then
                echo "Required $label missing at $url" >&2
                exit 1
            fi
            echo "$label has not been published; using an empty bootstrap catalog."
            printf '%s\n' "$empty_json" > "$dest"
            ;;
        *)
            echo "$label fetch returned HTTP $status from $url" >&2
            exit 1
            ;;
    esac
}

sync_archive_packages() {
    local index_file=$1 jq_array=$2 pkg_base_url=$3 dest_dir=$4
    mkdir -p "$dest_dir"
    local archive_name expected_sha src_url target
    while IFS=$'\t' read -r archive_name expected_sha; do
        [[ -n $archive_name ]] || continue
        if [[ $archive_name == */* || $archive_name == *..* ]]; then
            echo "Unsafe archive filename: $archive_name" >&2
            exit 1
        fi
        src_url="${pkg_base_url%/}/$archive_name"
        target="$dest_dir/$archive_name"
        if [[ $src_url == file://* ]]; then
            local src_path=${src_url#file://}
            if [[ -f $src_path ]]; then
                cp -- "$src_path" "$target"
            else
                continue
            fi
        else
            curl --fail --silent --show-error --location --retry 3 --max-time 60 \
                --output "$target" "$src_url"
        fi
        if [[ -n $expected_sha ]]; then
            printf '%s  %s\n' "$expected_sha" "$target" | sha256sum -c - >/dev/null
        fi
    done < <(jq -r ".${jq_array}[] | select(.archive_url != null and .archive_url != \"\") | [(.archive_url | split(\"/\") | last), (.sha256 // \"\")] | @tsv" "$index_file")
}

catalog_url=${FENO_CATALOG_URL:-https://raw.githubusercontent.com/fenocroft/feno-plugins/main/dist/index.json}
fetch_catalog_json "$catalog_url" "$scratch/plugins.json" "${FENO_REQUIRE_CATALOG:-false}" '{"schema_version":1,"plugins":[]}' 'Plugin catalog'
jq -e '
    .schema_version == 1 and (.plugins | type == "array") and
    all(.plugins[];
        (.id | type == "string") and (.name | type == "string") and
        (.description | type == "string") and
        (.tier == "official" or .tier == "verified" or .tier == "community"))
' "$scratch/plugins.json" >/dev/null

skills_url=${FENO_SKILLS_URL:-https://raw.githubusercontent.com/fenocroft/feno-skills/main/dist/index.json}
fetch_catalog_json "$skills_url" "$scratch/skills.json" "${FENO_REQUIRE_SKILLS:-false}" '{"schema_version":1,"skills":[]}' 'Skills catalog'
jq -e '
    .schema_version == 1 and (.skills | type == "array") and
    all(.skills[];
        (.name | type == "string") and (.description | type == "string") and
        (.category | type == "string"))
' "$scratch/skills.json" >/dev/null
skills_pkg_base=${FENO_SKILLS_PACKAGES_URL_BASE:-${skills_url%/*}/packages}
mkdir -p "$scratch/skills-packages"
sync_archive_packages "$scratch/skills.json" skills "$skills_pkg_base" "$scratch/skills-packages"

playbooks_url=${FENO_PLAYBOOKS_URL:-https://raw.githubusercontent.com/fenocroft/feno-playbooks/main/dist/index.json}
fetch_catalog_json "$playbooks_url" "$scratch/playbooks.json" "${FENO_REQUIRE_PLAYBOOKS:-false}" '{"schema_version":1,"playbooks":[]}' 'Playbooks catalog'
jq -e '
    .schema_version == 1 and (.playbooks | type == "array") and
    all(.playbooks[];
        (.slug | type == "string") and (.name | type == "string") and
        (.description | type == "string") and (.category | type == "string"))
' "$scratch/playbooks.json" >/dev/null
playbooks_pkg_base=${FENO_PLAYBOOKS_PACKAGES_URL_BASE:-${playbooks_url%/*}/packages}
mkdir -p "$scratch/playbooks-packages"
sync_archive_packages "$scratch/playbooks.json" playbooks "$playbooks_pkg_base" "$scratch/playbooks-packages"

rm -rf -- content/docs
mv -- "$scratch/docs" content/docs
mv -- "$scratch/plugins.json" data/plugins.json

cp -- "$scratch/skills.json" data/skills.json
mv -- "$scratch/skills.json" static/skills/v1/index.json
rm -rf -- static/skills/v1/packages
mv -- "$scratch/skills-packages" static/skills/v1/packages

cp -- "$scratch/playbooks.json" data/playbooks.json
mv -- "$scratch/playbooks.json" static/playbooks/v1/index.json
rm -rf -- static/playbooks/v1/packages
mv -- "$scratch/playbooks-packages" static/playbooks/v1/packages
