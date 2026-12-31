#!/bin/bash
# Static checks that need no Apple toolchain.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
fail=0

echo "== credential files must stay blank"
# Real client ids and secrets belong only in CryptCloudViewer/Secret.local.xcconfig, which git ignores.
if git ls-files | grep -E '(^|/)Secret\.local\.xcconfig$'; then
  echo "::error::Secret.local.xcconfig must not be in the repository"; fail=1
fi
if grep -nE '(client_id|client_secret|GIDSigninDebugKey|kReceiverAppID)[[:space:]]*=[[:space:]]*"[^"]+"' \
    RemoteCloud/RemoteCloud/Secret.swift CryptCloudViewer/CryptCloudViewer/Secret.swift | sed -E 's/=.*/= <redacted>/' | grep .; then
  echo "::error::Secret.swift contains a non-empty credential"; fail=1
fi
if grep -nE '^[[:space:]]*[A-Za-z_]+[[:space:]]*=[[:space:]]*[^[:space:]]' CryptCloudViewer/CryptCloudViewer/Secret.xcconfig |
    grep -v ':DRIME_CALLBACK_SCHEME = info.lithium03.ccViewer.drime$' | sed -E 's/=.*/= <redacted>/' | grep .; then
  echo "::error::Secret.xcconfig contains a non-empty credential"; fail=1
fi

echo "== JSON, string catalogs and property lists"
python3 - <<'PY' || fail=1
import json, plistlib, subprocess, sys
bad = 0
for f in subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0"):
    try:
        if f.endswith((".json", ".xcstrings")):
            with open(f, encoding="utf-8") as h:
                json.load(h)
        elif f.endswith((".plist", ".entitlements")):
            with open(f, "rb") as h:
                plistlib.load(h)
    except Exception as e:
        print(f"::error file={f}::{e}")
        bad = 1
sys.exit(bad)
PY

echo "== translations"
python3 .github/scripts/check-strings.py || fail=1

echo "== shell scripts"
# Existing scripts carry warnings, so only errors block. SC2068: the library names hold no spaces.
git ls-files -z '*.sh' | xargs -0 shellcheck --severity=error --exclude=SC2068 || fail=1

exit "$fail"
