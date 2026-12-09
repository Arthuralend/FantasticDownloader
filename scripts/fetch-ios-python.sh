#!/usr/bin/env bash
# Готовит встроенный движок для iOS:
#   Vendor/Python.xcframework  — CPython для iOS (проект BeeWare)
#   Vendor/app_packages        — yt-dlp, решатель JS-задач YouTube (yt-dlp-ejs), certifi
set -euo pipefail
cd "$(dirname "$0")/.."

PY_TAG="${PY_TAG:-3.14-b15}"
PY_VER="${PY_TAG%%-*}"
PY_BUILD="${PY_TAG##*-}"

mkdir -p Vendor
if [ ! -d Vendor/Python.xcframework ]; then
  echo "→ Python $PY_TAG для iOS"
  curl -fsSL --retry 3 -o Vendor/python-ios.tar.gz \
    "https://github.com/beeware/Python-Apple-support/releases/download/$PY_TAG/Python-$PY_VER-iOS-support.$PY_BUILD.tar.gz"
  tar -xzf Vendor/python-ios.tar.gz -C Vendor Python.xcframework
  rm Vendor/python-ios.tar.gz
fi

echo "→ yt-dlp и зависимости"
rm -rf Vendor/app_packages
python3 -m pip install --quiet --no-compile --no-deps --target Vendor/app_packages \
  "yt-dlp${YTDLP_VERSION:+==$YTDLP_VERSION}" yt-dlp-ejs certifi
find Vendor/app_packages -name "__pycache__" -type d -prune -exec rm -rf {} +
rm -rf Vendor/app_packages/bin Vendor/app_packages/share
ls Vendor/app_packages
