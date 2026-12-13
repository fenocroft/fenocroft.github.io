# FenoCroft website and package repositories

This Zola site publishes `fenocroft.dev`, the installer, signed APT and RPM
repositories, and the signed MCP catalog at `/catalog/v1/index.json` and
`/catalog/v1/index.json.asc`. Edit reference pages in
[`feno-agent/docs`](https://github.com/fenocroft/feno-agent/tree/main/docs).
The sync also supports the old `site/content/docs` layout during cutover.
The catalog comes from `feno-plugins/main:dist/index.json` and uses the WP-15
shape: fields from `[plugin]` are directly in each `plugins[]` entry, and
`capabilities`, `distribution`, `config_template`, and `policy_preset` remain
nested. Generated content and repository files are ignored by Git.

The package job indexes two stable `vX.Y.Z` releases per source, ordered by
publication time. It includes `feno-agent` and `feno-ui`; only official
`fenocroft/feno-mcp-*` catalog entries add package sources. Repos without stable
releases are skipped. Both architectures of each DEB and RPM must match the
release's `SHA256SUMS`; missing or mismatched assets fail the deployment.
Skills and playbooks are distributed through their signed catalogs and archives,
not as native packages.
The final site and package tree must be under 750 MB.

## Local verification

Use Zola 0.21.0, Git with SHA-256 clone support (Debian 13 supplies Git 2.47),
curl, jq, Python 3, and ShellCheck. Pages uses `actions/checkout` for this SHA-1
repository; sync uses Git protocol v2 to clone the SHA-256 `feno-agent` source
independently. The catalog is retrieved as JSON over HTTPS. The signed repository test
also needs GnuPG, dpkg, `apt-ftparchive`, RPM build/sign tools, `createrepo_c` with
zstd support, zstd, and Docker or Podman.

```sh
# Live public sources and canonical build
bash scripts/sync-external-sources.sh
zola check
zola build

# Isolated fixtures; the same checks run in Actions without deployment secrets
shellcheck -x scripts/*.sh
shellcheck -s sh static/install.sh
bash scripts/test-sync-external-sources.sh
CONTAINER_ENGINE=podman bash scripts/test-repo-e2e.sh
```

To build the fixtures and indexes in a container instead of installing packaging
tools on the host, set `FENO_REPO_BUILD_IMAGE=docker.io/library/debian:13`.
CI also uses Debian 13 for signing because Ubuntu 24.04's `createrepo_c` lacks
zstd support.
The tests cover both docs layouts, missing and required catalogs, official
release discovery, checksum rejection, signed catalog output, installer
integrity, and APT/DNF installs on Debian 12, Fedora 43, and Rocky Linux 9.
The sync test leaves fixture catalog data in the ignored `data/plugins.json`;
run the normal sync again before a local production build.

For a local checkout override, set `FENO_AGENT_CHECKOUT` to the sibling `feno-agent`
checkout or `agent-cutover` worktree. To exercise sparse checkout against a local
Git repo, set `FENO_AGENT_URL=file:///absolute/path/to/feno-agent`. The script also
accepts `FENO_AGENT_REF` (default `main`) and `FENO_CATALOG_URL` (HTTP(S) or `file://`).
A catalog HTTP 404 yields an empty v1 catalog during bootstrap. Other fetch or
validation failures stop the build. When WP-15 is publishing, set the
repository variable `FENO_REQUIRE_CATALOG=true` to fail on a 404. Dispatches with
`catalog-updated` already require the file.

## Pages cutover

### 1. Stage on `fenocroft.github.io`

1. In `fenocroft/fenocroft.github.io`, set **Settings → Pages → Source** to
   **GitHub Actions**, leaving **Custom domain** empty. The deployment reads its
   base URL from Pages. The repo and artifact have no `CNAME` file.
2. Keep the repository Actions variable `FENO_PAGES_DEPLOY_ENABLED` unset while
   running **Website and signed package repositories** on `main`. The verify job
   runs with fixture packages and a temporary key. The deployment job is skipped.
3. In the new repo's protected `github-pages` environment, allow `main`.
   Configure organization Actions secrets and variables with selected-repository
   access limited to `fenocroft.github.io`. Set variable `FENO_GPG_KEY_ID` to the
   existing signing subkey's full fingerprint, secret `FENO_GPG_PRIVATE_KEY` to
   the armored secret-subkey export with the primary secret key removed, and
   secret `FENO_GPG_PASSPHRASE` to its passphrase if one is used. Repository
   and environment settings of the same name override organization values.
   Only the deploy job references these secrets; organization access is scoped
   to the repository, not the environment. Keep the old repo's
   configuration intact through verification and rollback. The live APT and RPM
   metadata both verified with `641856EF76EE0C528E7F0EFC9CF93C1F78C73014`
   during WP-14 preparation.
4. Manually set repository variable `FENO_PAGES_DEPLOY_ENABLED=true`, then run the
   workflow on `main` again. This publishes the real, signed site to
   `https://fenocroft.github.io`. After enabling, `main` pushes and the
   `docs-updated`, `release-published`, and `catalog-updated` dispatches rebuild
   it automatically. A deployment requires the exact repo
   `fenocroft/fenocroft.github.io`, `refs/heads/main`, a non-PR event,
   `vars.FENO_PAGES_DEPLOY_ENABLED == 'true'`, a passing verify job, and the
   `github-pages` environment rules. If the signing secret is absent or fails
   validation, the job stops before upload. Scope any dispatch token to
   **Contents: write** on this repo.
5. From a clean verification directory, capture the public key clients already
   trust, and check the live and staging origins with it:

   ```bash
   set -euo pipefail
   curl -fsS https://fenocroft.dev/feno.gpg -o trusted-feno.gpg
   verify_origin() {
       local origin=$1 path fingerprint
       for path in / /install.sh /gpg.key /feno.gpg /apt/dists/stable/InRelease \
           /rpm/repodata/repomd.xml /rpm/repodata/repomd.xml.asc \
           /apt/feno.sources /rpm/feno.repo; do
           test "$(curl -fsS -o /dev/null -w '%{http_code}' "$origin$path")" = 200
       done
       curl -fsS "$origin/apt/dists/stable/InRelease" -o InRelease
       curl -fsS "$origin/rpm/repodata/repomd.xml" -o repomd.xml
       curl -fsS "$origin/rpm/repodata/repomd.xml.asc" -o repomd.xml.asc
       curl -fsS "$origin/feno.gpg" -o origin-feno.gpg
       curl -fsS "$origin/gpg.key" -o origin-gpg.key
       gpg --batch --yes --dearmor --output origin-armor.gpg origin-gpg.key
       fingerprint=$(gpgv --keyring "$PWD/trusted-feno.gpg" --status-fd 1 InRelease |
           awk '$2 == "VALIDSIG" {print $3}')
       test "$fingerprint" = "$EXPECTED_SIGNING_FINGERPRINT"
       fingerprint=$(gpgv --keyring "$PWD/trusted-feno.gpg" --status-fd 1 repomd.xml.asc repomd.xml |
           awk '$2 == "VALIDSIG" {print $3}')
       test "$fingerprint" = "$EXPECTED_SIGNING_FINGERPRINT"
       gpgv --keyring "$PWD/origin-feno.gpg" InRelease
       gpgv --keyring "$PWD/origin-armor.gpg" repomd.xml.asc repomd.xml
   }
   # Set EXPECTED_SIGNING_FINGERPRINT to the existing full signing subkey fingerprint first.
   verify_origin https://fenocroft.dev
   verify_origin https://fenocroft.github.io
   ```

   Also check the staged catalog signature with `gpgv` and test `apt update` and
   `dnf makecache` against staging in disposable clients using the exported keys.
   Confirm package versions on staging match the old live archive for `feno`.
   Keep the live URL, signing subkey, APT release identity, and package descriptor
   URLs unchanged.

### 2. Transfer the domain

1. With the verified staging deployment ready, clear `fenocroft.dev` from **Settings
   → Pages** on `feno-agent`, then disable its Pages site.
2. Immediately set `fenocroft.dev` under **Custom domain** on the new repo and
   enable **Enforce HTTPS** when available. Leave DNS and vanity redirects
   unchanged; the apex and `www` already point to GitHub Pages.
3. Run the new workflow again so the generated site URLs use `fenocroft.dev`.
   Run `verify_origin https://fenocroft.dev` throughout the handoff and after
   deployment. If the domain or trust checks fail and the handoff cannot be
   completed promptly, remove the custom domain from the new repo and restore
   GitHub Actions Pages and the domain on `feno-agent`. Do not prune the old
   deployment files until the new site is healthy. GitHub controls routing and
   TLS provisioning; verify the handoff rather than assuming it is instantaneous.

### 3. Retire old publishing and verify dispatch

1. Install `FENOCROFT_PAGES_DISPATCH_TOKEN` in `feno-agent` (write access only to
   the new Pages repo's contents), then land the cleanup from `agent-cutover`.
   The docs move to `docs/` without changing public paths. Manually published
   releases notify via the `published` event; the automated release pipeline
   calls the notifier directly because its default token suppresses that event.
2. In the new repo, confirm the docs dispatch triggers a successful deployment.
   If a manual integration check is needed, use:

   ```sh
   gh api repos/fenocroft/fenocroft.github.io/dispatches -f event_type=docs-updated
   gh run list --repo fenocroft/fenocroft.github.io --workflow deploy-pages.yml --event repository_dispatch
   ```

   After the run, repeat the live checks above, verify `/catalog/v1/index.json`
   and its signature, and check the `fenocroft.sh` installer redirect.
3. Remove `FENO_GPG_PRIVATE_KEY`, `FENO_GPG_PASSPHRASE` and `FENO_GPG_KEY_ID`
   from `feno-agent`. Its GitHub release assets still publish SHA256SUMS and a
   Sigstore bundle; new release tarballs no longer get an optional detached GPG
   checksum signature from that repo. Existing releases keep their signatures.
