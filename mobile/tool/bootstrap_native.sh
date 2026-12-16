#!/usr/bin/env bash
set -euo pipefail

MOBILE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMP_PROJECT="$(mktemp -d)"
trap 'rm -rf "$TEMP_PROJECT"' EXIT

for platform in android ios; do
  if [[ -e "$MOBILE_ROOT/$platform" ]]; then
    echo "Katalog $platform już istnieje; nie nadpisuję go." >&2
    exit 1
  fi
done

if ! command -v flutter >/dev/null 2>&1; then
  echo "Nie znaleziono flutter. Zainstaluj Flutter SDK i dodaj flutter/bin do PATH." >&2
  exit 1
fi

flutter create --platforms=android,ios --project-name=chwytak --org=pl.floressek --no-pub "$TEMP_PROJECT/project"
for platform in android ios; do
  cp -R "$TEMP_PROJECT/project/$platform" "$MOBILE_ROOT/$platform"
done

echo "Dodano natywne katalogi android/ i ios/."
echo "Następny krok: flutter pub get oraz dart run build_runner build --delete-conflicting-outputs."
