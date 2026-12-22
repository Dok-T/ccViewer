#!/bin/bash
# Static checks that need no Apple toolchain.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
fail=0

echo "== credential files must stay blank"
# These files are tracked as templates: real client ids and secrets belong only in a local copy.
if grep -nE '(client_id|client_secret|GIDSigninDebugKey|kReceiverAppID)[[:space:]]*=[[:space:]]*"[^"]+"' \
    RemoteCloud/RemoteCloud/Secret.swift CryptCloudViewer/CryptCloudViewer/Secret.swift | sed -E 's/=.*/= <redacted>/' | grep .; then
  echo "::error::Secret.swift contains a non-empty credential"; fail=1
fi
if grep -nE '^[[:space:]]*(kReceiverAppID|GIDClientID|GIDURLScheme)[[:space:]]*=[[:space:]]*[^[:space:]]' \
    CryptCloudViewer/CryptCloudViewer/Secret.xcconfig | sed -E 's/=.*/= <redacted>/' | grep .; then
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

echo "== shell scripts"
# Existing scripts carry warnings, so only errors block. SC2068: the library names hold no spaces.
git ls-files -z '*.sh' | xargs -0 shellcheck --severity=error --exclude=SC2068 || fail=1

exit "$fail"
