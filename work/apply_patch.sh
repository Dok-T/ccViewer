#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/ffmpeg"

patch -N -p1 <../ffmpeg_mov.patch
