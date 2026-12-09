#!/usr/bin/env bash
# Генерирует Xcode-проект и открывает его. Запускать на Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "→ Устанавливаю XcodeGen через Homebrew…"
  brew install xcodegen
fi

xcodegen generate
open FantasticDownloader.xcodeproj
