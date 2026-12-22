#!/bin/bash
# Fetches the sources which are not submodules, at pinned versions (work/clone.sh takes the branch heads).
set -euo pipefail
cd "$(dirname "$0")/../.."

# the revision of the last ffmpeg.a that was committed to this repository
FFMPEG_REV=3eb0cb3b0b0c4ad3ca14818adb26e0f2b6fa1c6c
# v1.1.2
LIBARIBCAPTION_REV=c64c23b8905ba514b87c9789269e9f66f949ffe0

fetch() { # url revision directory
  rm -rf "$3"
  git init -q "$3"
  git -C "$3" fetch -q --depth 1 "$1" "$2"
  git -C "$3" checkout -q FETCH_HEAD
}

git submodule update --init --depth 1
fetch https://github.com/FFmpeg/FFmpeg.git "$FFMPEG_REV" work/ffmpeg
fetch https://github.com/xqq/libaribcaption.git "$LIBARIBCAPTION_REV" work/libaribcaption
(cd work && ./apply_patch.sh)
