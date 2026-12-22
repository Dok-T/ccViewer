#!/bin/bash
# Fetches the sources of the native libraries: the submodules, then FFmpeg and libaribcaption.
set -euo pipefail
cd "$(dirname "$0")/../.."

git submodule update --init --depth 1
work/clone.sh
work/apply_patch.sh
