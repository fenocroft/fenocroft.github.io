#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
destination=$(realpath -m -- "${ASSETS_DIR:?set ASSETS_DIR for the package downloads}")
if [[ -e $destination ]]; then
    echo "Use a new asset directory: $destination" >&2
    exit 1
fi
mkdir -p -- "$(dirname -- "$destination")"
temporary=$(mktemp -d "$(dirname -- "$destination")/.releases.XXXXXXXX")
trap 'rm -rf -- "$temporary"' EXIT
mkdir "$temporary/packages"
export GH_TOKEN=${GH_TOKEN:-${GITHUB_TOKEN:-}}

sources="$temporary/sources"
printf 'fenocroft/feno-agent\tfeno\tfeno\n' > "$sources"
catalog=${CATALOG_JSON:-$root/data/plugins.json}
if [[ -f $catalog ]]; then
    jq -r '
        [.plugins[] | select(.tier == "official") |
         [.repo_slug, (.distribution.apt_package // (.repo_slug | split("/") | last)),
                      (.distribution.rpm_package // (.repo_slug | split("/") | last))]]
        | unique[] | @tsv
    ' "$catalog" >> "$sources"
fi

fetch_repo() {
    local repository=$1 deb=$2 rpm=$3 tags tag version stage file digest
    local -a files patterns
    tags=$(
        gh api --paginate "repos/$repository/releases?per_page=2" |
            jq -sr '
                [.[][] | select(.draft == false and .prerelease == false and
                                (.tag_name | test("^v[0-9]+\\.[0-9]+\\.[0-9]+$")))]
                | sort_by(.published_at) | reverse | .[:2][] | .tag_name
            '
    )
    if [[ -z $tags ]]; then
        echo "$repository: no stable releases."
        return
    fi
    while IFS= read -r tag; do
        version=${tag#v}
        stage=$(mktemp -d "$temporary/release.XXXXXXXX")
        files=(
            "${deb}_${version}_amd64.deb" "${deb}_${version}_arm64.deb"
            "$rpm-$version-1.x86_64.rpm" "$rpm-$version-1.aarch64.rpm"
        )
        patterns=(--pattern SHA256SUMS)
        for file in "${files[@]}"; do
            patterns+=(--pattern "$file")
        done
        gh release download "$tag" --repo "$repository" --dir "$stage" "${patterns[@]}"
        (
            cd "$stage"
            for file in "${files[@]}"; do
                # Match canonical asset basenames, never paths listed by the manifest.
                digest=$(awk -v file="$file" '
                    NF == 2 && ($2 == file || $2 == "*" file) && length($1) == 64 &&
                        $1 !~ /[^0-9a-fA-F]/ { digest = $1; count++ }
                    END { if (count != 1) exit 1; print digest }
                ' SHA256SUMS)
                printf '%s  %s\n' "$digest" "$file" | sha256sum -c -
                if [[ -e $temporary/packages/$file ]]; then
                    echo "Duplicate package asset: $file" >&2
                    exit 1
                fi
                mv -- "$file" "$temporary/packages/"
            done
        )
        rm -r -- "$stage"
    done <<< "$tags"
}

plugin_package='^feno-mcp-[a-z0-9][a-z0-9-]*$'
declare -A seen
while IFS=$'\t' read -r repository deb rpm; do
    if [[ $repository != fenocroft/feno-agent ||
        $deb != feno || $rpm != feno ]]; then
        if [[ ! $repository =~ ^fenocroft/feno-mcp-[a-z0-9][a-z0-9-]*$ ||
            ! $deb =~ $plugin_package || ! $rpm =~ $plugin_package ]]; then
            echo "Invalid official package source: $repository ($deb, $rpm)" >&2
            exit 1
        fi
    fi
    if [[ -v seen[$repository] ]]; then
        echo "Conflicting package names for $repository" >&2
        exit 1
    fi
    seen[$repository]=1
    fetch_repo "$repository" "$deb" "$rpm"
done < "$sources"

mv -- "$temporary/packages" "$destination"
