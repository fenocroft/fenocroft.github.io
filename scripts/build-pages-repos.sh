#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
umask 022

# shellcheck source=scripts/signing.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/signing.sh"

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
catalog=${CATALOG_JSON:-$root/data/plugins.json}
public=$(realpath -- "${PUBLIC_DIR:?set PUBLIC_DIR to the built Zola site}")
assets=$(realpath -- "${ASSETS_DIR:?set ASSETS_DIR to the directory of verified release packages}")
if [[ ! -f $public/apt/feno.sources || ! -f $public/rpm/feno.repo || ! -d $assets ]]; then
    echo 'Expected a built site with both repository descriptors and an asset directory' >&2
    exit 1
fi
check_signing_subkey

work=$(mktemp -d "$(dirname -- "$public")/.repos.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
epoch=${SOURCE_DATE_EPOCH:-$(date +%s)}
release_date=$(date -u -d "@$epoch" -R)

gpg --batch --armor --export "$GPG_KEY_ID" > "$work/gpg.key"
gpg --batch --export "$GPG_KEY_ID" > "$work/feno.gpg"
test -s "$work/gpg.key"
test -s "$work/feno.gpg"
mkdir -m 0700 "$work/verify"
printf '%s\n' "${FENO_GPG_PASSPHRASE:-}" > "$work/passphrase"
chmod 0600 "$work/passphrase"

mkdir -p "$work/apt/pool/main" "$work/rpm/Packages"
package_name='^feno(-mcp-[a-z0-9][a-z0-9-]*)?$'
shopt -s nullglob
for deb in "$assets"/*.deb; do
    name=$(dpkg-deb --field "$deb" Package)
    version=$(dpkg-deb --field "$deb" Version)
    arch=$(dpkg-deb --field "$deb" Architecture)
    # The agent's nfpm recipe sets Debian revision 1. Release filenames use
    # the upstream version; apt-ftparchive keeps the full version in Packages.
    if [[ $name == feno ]]; then
        version=${version%-1}
    fi
    if [[ ! $name =~ $package_name || ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ||
        ! $arch =~ ^(amd64|arm64)$ || ${deb##*/} != "${name}_${version}_${arch}.deb" ]]; then
        echo "Unexpected Debian asset: $deb" >&2
        exit 1
    fi
    pool="$work/apt/pool/main/${name:0:1}/$name"
    mkdir -p "$pool"
    cp -- "$deb" "$pool/"
done

(
    cd "$work/apt"
    for arch in amd64 arm64; do
        index="dists/stable/main/binary-$arch"
        mkdir -p "$index"
        apt-ftparchive --arch "$arch" packages pool/main > "$index/Packages"
        gzip -9n -c "$index/Packages" > "$index/Packages.gz"
    done
    apt-ftparchive \
        -o "APT::FTPArchive::Release::Date=$release_date" \
        -o APT::FTPArchive::Release::Origin=Fenocroft \
        -o APT::FTPArchive::Release::Label=FenoCroft \
        -o APT::FTPArchive::Release::Suite=stable \
        -o APT::FTPArchive::Release::Codename=stable \
        -o 'APT::FTPArchive::Release::Architectures=amd64 arm64' \
        -o APT::FTPArchive::Release::Components=main \
        release dists/stable > "$work/Release"
    mv -- "$work/Release" dists/stable/Release

    sign_with_gpg --armor --detach-sign --output dists/stable/Release.gpg dists/stable/Release
    sign_with_gpg --clearsign --output dists/stable/InRelease dists/stable/Release
    gpgv --homedir "$work/verify" --keyring "$work/feno.gpg" dists/stable/Release.gpg dists/stable/Release
    gpgv --homedir "$work/verify" --keyring "$work/feno.gpg" \
        --output "$work/InRelease.verified" dists/stable/InRelease
    cmp dists/stable/Release "$work/InRelease.verified"
)

mkdir "$work/rpmdb"
rpm --dbpath "$work/rpmdb" --initdb
rpmkeys --dbpath "$work/rpmdb" --import "$work/gpg.key"
for rpm in "$assets"/*.rpm; do
    metadata=$(rpm -qp --qf '%{NAME} %{VERSION} %{RELEASE} %{ARCH}\n' "$rpm")
    read -r name version release arch <<< "$metadata"
    if [[ ! $name =~ $package_name || ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $release != 1 ||
        ! $arch =~ ^(x86_64|aarch64)$ || ${rpm##*/} != "$name-$version-$release.$arch.rpm" ]]; then
        echo "Unexpected RPM asset: $rpm" >&2
        exit 1
    fi
    package="$work/rpm/Packages/${rpm##*/}"
    cp -- "$rpm" "$package"
    # Replace any publisher signature so clients only need the distribution key.
    rpmsign --define "__gpg $(command -v gpg)" --define '_signature gpg' --define '_openpgp_sign gpg' \
        --define "_gpg_name $GPG_KEY_ID!" --define "_openpgp_sign_id $GPG_KEY_ID!" \
        --define '_gpg_digest_algo sha256' \
        --define "_gpg_sign_cmd_extra_args --batch --pinentry-mode loopback --passphrase-file '$work/passphrase'" \
        --resign "$package"
    verification=$(rpmkeys --dbpath "$work/rpmdb" --checksig --verbose "$package")
    if ! grep -Eiq 'signature.*: OK' <<< "$verification"; then
        printf 'Missing verified RPM signature:\n%s\n' "$verification" >&2
        exit 1
    fi
done

createrepo_c --database --compress-type=zstd \
    --revision="$epoch" --set-timestamp-to-revision "$work/rpm"
repomd="$work/rpm/repodata/repomd.xml"
sign_with_gpg --armor --detach-sign --output "$repomd.asc" "$repomd"
gpgv --homedir "$work/verify" --keyring "$work/feno.gpg" "$repomd.asc" "$repomd"
cp -- "$work/gpg.key" "$repomd.key"

mkdir -p "$work/catalog/v1"
if [[ -f $catalog ]]; then
    cp -- "$catalog" "$work/catalog/v1/index.json"
else
    printf '{"schema_version":1,"plugins":[]}\n' > "$work/catalog/v1/index.json"
fi
index="$work/catalog/v1/index.json"
sign_with_gpg --armor --detach-sign --output "$index.asc" "$index"
gpgv --homedir "$work/verify" --keyring "$work/feno.gpg" "$index.asc" "$index"

# Replace only the generated repository paths; keep the Pages site and its descriptors.
paths=(apt/pool apt/dists rpm/Packages rpm/repodata catalog/v1 gpg.key feno.gpg)
mkdir -p "$public/catalog"
read -r bytes _ < <(du -sb -- "$public")
for path in "${paths[@]}"; do
    if [[ -e $public/$path ]]; then
        read -r old_bytes _ < <(du -sb -- "$public/$path")
        (( bytes -= old_bytes ))
    fi
    read -r new_bytes _ < <(du -sb -- "$work/$path")
    (( bytes += new_bytes ))
done
if (( bytes >= 750000000 )); then
    echo "Pages artifact reaches the 750 MB budget ($bytes bytes)" >&2
    exit 1
fi
for path in "${paths[@]}"; do
    rm -rf -- "${public:?}/$path"
    mv -- "$work/$path" "$public/$path"
done
read -r bytes _ < <(du -sb -- "$public")
test "$bytes" -lt 750000000
printf 'Verified both repositories; Pages tree: %s bytes\n' "$bytes"
