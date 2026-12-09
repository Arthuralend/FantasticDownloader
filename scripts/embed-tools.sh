#!/usr/bin/env bash
# Встраивает движок загрузки (yt-dlp, ffmpeg, ffprobe, deno) внутрь .app,
# чтобы пользователю ничего не нужно было скачивать.
#
#   scripts/embed-tools.sh "path/to/Fantastic Downloader.app" arm64|x86_64
set -euo pipefail

APP="$1"
ARCH="$2"
CACHE="${TOOLS_CACHE:-$PWD/.tools-cache}/$ARCH"
mkdir -p "$CACHE"

case "$ARCH" in
  arm64)  FF_ARCH=arm64; DENO_ARCH=aarch64 ;;
  x86_64) FF_ARCH=amd64; DENO_ARCH=x86_64 ;;
  *) echo "unknown arch: $ARCH" >&2; exit 1 ;;
esac

fetch() {
  local url="$1" out="$2"
  if [ ! -s "$out" ]; then
    echo "→ $url"
    curl -fsSL --retry 3 -o "$out" "$url"
  fi
}

fetch "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos" "$CACHE/yt-dlp"
fetch "https://ffmpeg.martin-riedl.de/redirect/latest/macos/$FF_ARCH/release/ffmpeg.zip" "$CACHE/ffmpeg.zip"
fetch "https://ffmpeg.martin-riedl.de/redirect/latest/macos/$FF_ARCH/release/ffprobe.zip" "$CACHE/ffprobe.zip"
fetch "https://github.com/denoland/deno/releases/latest/download/deno-$DENO_ARCH-apple-darwin.zip" "$CACHE/deno.zip"

HELPERS="$APP/Contents/Helpers"
rm -rf "$HELPERS"
mkdir -p "$HELPERS"

cp "$CACHE/yt-dlp" "$HELPERS/yt-dlp"
for tool in ffmpeg ffprobe deno; do
  rm -rf "$CACHE/$tool-unzipped"
  ditto -x -k "$CACHE/$tool.zip" "$CACHE/$tool-unzipped"
  found=$(find "$CACHE/$tool-unzipped" -type f -name "$tool" | head -1)
  [ -n "$found" ] || { echo "в архиве нет $tool" >&2; exit 1; }
  cp "$found" "$HELPERS/$tool"
done

chmod 755 "$HELPERS"/*
xattr -cr "$HELPERS"

# Вложенный код нужно подписать до подписи самого приложения.
for f in "$HELPERS"/*; do
  codesign --force --sign - "$f"
done
codesign --force --sign - "$APP"

echo "Встроено в $HELPERS:"
for f in "$HELPERS"/*; do
  echo "  $(basename "$f"): $(lipo -archs "$f" 2>/dev/null || echo '?') $(du -h "$f" | cut -f1)"
done

# Быстрая проверка, что бинарники запускаются (только для родной архитектуры раннера).
if [ "$(uname -m)" = "$ARCH" ]; then
  "$HELPERS/yt-dlp" --version
  "$HELPERS/ffmpeg" -hide_banner -version | head -1
  "$HELPERS/ffprobe" -hide_banner -version | head -1
  "$HELPERS/deno" --version | head -1
fi
