#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=${1:?set fixture working directory}
mkdir "$work/bin"
cat > "$work/bin/gh" <<'PY'
#!/usr/bin/env python3
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys

args = sys.argv[1:]
if args[:2] == ["api", "--paginate"]:
    repo = re.fullmatch(r"repos/fenocroft/([^/]+)/releases\?per_page=2", args[2])[1]
    versions = {
        "feno-agent": ["0.1.1", "0.1.2", "0.1.0", "0.0.9"],
        "feno-ui": ["0.1.0"],
        "feno-skills": ["0.1.0"],
        "feno-playbooks": ["0.1.0"],
        "feno-mcp-github": ["0.1.0"],
        "feno-mcp-pending": [],
    }[repo]
    releases = [
        {"tag_name": f"v{version}", "draft": False, "prerelease": version == "0.1.2",
         "published_at": f"2026-01-{20 - i:02}T00:00:00Z"}
        for i, version in enumerate(versions)
    ]
    for offset in range(0, max(1, len(releases)), 2):
        print(json.dumps(releases[offset:offset + 2]))
elif args[:2] == ["release", "download"]:
    version = args[2].removeprefix("v")
    repo = args[args.index("--repo") + 1]
    package = {
        "fenocroft/feno-agent": "feno",
        "fenocroft/feno-ui": "feno-desktop",
        "fenocroft/feno-skills": "feno-skills",
        "fenocroft/feno-playbooks": "feno-playbooks",
        "fenocroft/feno-mcp-github": "feno-mcp-github",
    }[repo]
    dest = Path(args[args.index("--dir") + 1])
    patterns = args[args.index("--dir") + 2:][1::2]
    if package in ("feno-skills", "feno-playbooks"):
        expected = [
            "SHA256SUMS", f"{package}_{version}_all.deb",
            f"{package}-{version}-1.noarch.rpm",
        ]
    else:
        expected = [
            "SHA256SUMS", f"{package}_{version}_amd64.deb", f"{package}_{version}_arm64.deb",
            f"{package}-{version}-1.x86_64.rpm", f"{package}-{version}-1.aarch64.rpm",
        ]
    assert patterns == expected, patterns
    with (dest / "SHA256SUMS").open("w") as sums:
        for name in patterns[1:]:
            file = shutil.copyfile(Path(os.environ["FIXTURE_ASSETS"]) / name, dest / name)
            digest = "0" * 64 if os.getenv("BAD_CHECKSUM") else hashlib.sha256(file.read_bytes()).hexdigest()
            print(f"{digest}  {name}", file=sums)
else:
    sys.exit(f"Unexpected gh arguments: {args}")
PY
chmod +x "$work/bin/gh"

export PATH="$work/bin:$PATH" FIXTURE_ASSETS="$work/assets"
export CATALOG_JSON="$root/scripts/fixtures/plugins.json"
ASSETS_DIR="$work/downloaded" bash "$root/scripts/fetch-release-assets.sh"
diff -qr "$work/assets" "$work/downloaded"
if BAD_CHECKSUM=1 ASSETS_DIR="$work/rejected" bash "$root/scripts/fetch-release-assets.sh"; then
    echo 'Release download accepted a bad checksum' >&2
    exit 1
fi
test ! -e "$work/rejected"
