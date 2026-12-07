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
#      as cover), which is not covered by AutoClip's MIT license. The cover is
#      replaced by a plain placeholder because the web build imports it, and
#      the web app's buttons that open the example project are removed.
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

# Without the media, the web app's "try the example" buttons only show an
# error. Remove them. Each edit must hit exactly once, or the build stops.
# patch <file> <perl substitution> <text that must be gone afterwards>
patch_once() {
  file="$1"; expr="$2"; gone="$3"
  before=$(grep -c -- "$gone" "$file" || true)
  [ "$before" = "1" ] || { echo "prepare-source: expected one '$gone' in $file, found $before; update the template" >&2; exit 1; }
  perl -0pi -e "$expr" "$file"
  after=$(grep -c -- "$gone" "$file" || true)
  [ "$after" = "0" ] || { echo "prepare-source: could not remove '$gone' from $file; update the template" >&2; exit 1; }
}
FE=frontend/src
# Home page, before an AI provider is set up: the example card next to the welcome text.
patch_once "$FE/features/studio/CreativeImport.tsx" \
  's{\n[ \t]*<figure className="ac-welcome-sample".*?</figure>}{}s' 'className="ac-welcome-sample"'
# Provider setup card: "try the example video first" link.
patch_once "$FE/features/studio/ImportSetupCard.tsx" \
  "s{\\n[^\\n]*t\\('先用示例视频看看效果'\\)[^\\n]*}{}" "先用示例视频看看效果"
# Empty project list: "see the example project" button, and its hint.
patch_once "$FE/pages/HomePage.tsx" \
  's{\n[ \t]*<div style=\{\{ marginTop: 18 \}\}>\s*<Btn[^\n]*用示例项目看看效果[^\n]*\n[ \t]*</div>}{}' '用示例项目看看效果'
patch_once "$FE/pages/HomePage.tsx" \
  's{从上方导入一段视频，或者先用示例项目看看出片效果。}{导入一段视频或粘贴链接，让 AI 帮你找到值得分享的片段。}' '从上方导入一段视频，或者先用示例项目看看出片效果。'
# Error help dialog: "try once with the example video" button.
patch_once "$FE/features/studio/DiagnosePanel.tsx" \
  "s{\\n[^\\n]*t\\('用示例视频试一次'\\)[^\\n]*}{}" "用示例视频试一次"
# The welcome text now stands alone: use the whole width for it.
printf '\n/* autoclip-railway: no example card next to the welcome text */\n.ac-welcome { grid-template-columns: minmax(0, 1fr); max-width: 760px; }\n' \
  >> "$FE/features/studio/quick-output.css"

echo "prepare-source: AutoClip source ready"
