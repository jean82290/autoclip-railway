#!/bin/sh
# Prepares the AutoClip source tree for the image.
#
# Usage: prepare-source.sh <source-dir> <neutral-cover.jpg>
#
#   1. Checks that the release still has the files this template relies on, so
#      an upgrade that moved something fails the build with a clear message
#      instead of producing an image that breaks at run time.
#   2. Removes the bundled example project's media. It is a 9-minute excerpt of
#      a third-party YouTube interview (with its transcript and a frame from it
#      as cover), which is not covered by AutoClip's MIT license. Without it the
#      app simply does not offer the example project. The cover is replaced by
#      a plain placeholder because the web build imports it.
#
# backend/tests is kept on purpose: AutoClip treats a tree with its tests as a
# source checkout and never turns on crash reporting for it.
set -eu

SRC="${1:?usage: prepare-source.sh <source-dir> <neutral-cover.jpg>}"
COVER="${2:?usage: prepare-source.sh <source-dir> <neutral-cover.jpg>}"
cd "$SRC"

missing=0
for path in \
  backend/main.py \
  backend/app_factory.py \
  backend/core/celery_app.py \
  backend/core/local_origin_guard.py \
  backend/api/v1/health.py \
  backend/services/example_project.py \
  backend/assets/example/manifest.json \
  scripts/ops/init_database.py \
  requirements.txt \
  frontend/package.json \
  frontend/package-lock.json \
  src-tauri/tauri.conf.json \
  LICENSE
do
  if [ ! -e "$path" ]; then
    echo "prepare-source: missing $path: this AutoClip release changed its layout; update the template" >&2
    missing=1
  fi
done

# Things the entrypoint passes on the command line or relies on.
grep -q "AUTOCLIP_DATA_DIR" backend/core/path_utils.py \
  || { echo "prepare-source: AUTOCLIP_DATA_DIR is no longer read by path_utils.py" >&2; missing=1; }
grep -q "AUTOCLIP_ALLOWED_ORIGINS" backend/core/local_origin_guard.py \
  || { echo "prepare-source: AUTOCLIP_ALLOWED_ORIGINS is no longer read by the origin guard" >&2; missing=1; }
for queue in processing video notification upload; do
  grep -q "$queue" docker-compose.yml \
    || { echo "prepare-source: queue '$queue' is gone from docker-compose.yml; check the worker queues" >&2; missing=1; }
done
[ "$missing" -eq 0 ] || exit 1

# 2. third-party example media
rm -f backend/assets/example/source.mp4 backend/assets/example/source.srt
cp "$COVER" backend/assets/example/cover.jpg

echo "prepare-source: AutoClip source ready"
