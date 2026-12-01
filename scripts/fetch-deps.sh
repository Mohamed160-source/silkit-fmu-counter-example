#!/usr/bin/env bash
# Download a SIL Kit release and the FMU Importer into third_party/dist/.
# Re-runnable: existing folders are left in place unless you pass --force.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/third_party/dist"
SILKIT_VERSION="5.0.8"
IMPORTER_VERSION="1.8.1"
FORCE=0
if [[ "${1:-}" == "--force" ]]; then
  FORCE=1
fi

mkdir -p "$DEST"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

download() {
  local url="$1"
  local out="$2"
  local expect="$3"
  echo "Downloading $url"
  curl -fL --retry 3 --retry-delay 2 -o "$out" "$url"
  local got
  got="$(sha256_file "$out")"
  if [[ "$got" != "$expect" ]]; then
    echo "Checksum mismatch for $out" >&2
    echo "  expected $expect" >&2
    echo "  got      $got" >&2
    exit 1
  fi
}

if [[ "$FORCE" -eq 1 || ! -x "$(find "$DEST/sil-kit" -type f -name sil-kit-registry -print -quit 2>/dev/null || true)" ]]; then
  os_id="$(. /etc/os-release && echo "${ID:-linux}")"
  version_id="$(. /etc/os-release && echo "${VERSION_ID:-0}")"
  case "$os_id" in
    ubuntu|debian|pop)
      major="${version_id%%.*}"
      if [[ "$major" -ge 24 ]]; then
        silkit_name="SilKit-${SILKIT_VERSION}-ubuntu-24.04-x86_64-gcc.zip"
        silkit_sha="b1dc751c9a44b9dd4a8822b085162a050f3293ff571fbdc9f132b7807ddebbe8"
      else
        silkit_name="SilKit-${SILKIT_VERSION}-ubuntu-22.04-x86_64-gcc.zip"
        silkit_sha="8872688a0e26806d86032fd865e7c9103e7a6c4489973e34f9ef1bd1809bcf10"
      fi
      ;;
    *)
      echo "No SIL Kit zip is selected for $os_id $version_id." >&2
      echo "Download a release from https://github.com/vectorgrp/sil-kit/releases and set SILKIT_HOME." >&2
      exit 1
      ;;
  esac
  download \
    "https://github.com/vectorgrp/sil-kit/releases/download/v${SILKIT_VERSION}/${silkit_name}" \
    "$tmp/silkit.zip" \
    "$silkit_sha"
  rm -rf "$DEST/sil-kit"
  mkdir -p "$DEST/sil-kit"
  unzip -q "$tmp/silkit.zip" -d "$DEST/sil-kit"
fi

importer_bin="$(find "$DEST/fmu-importer" -type f -name FmuImporter -print -quit 2>/dev/null || true)"
if [[ "$FORCE" -eq 1 || -z "$importer_bin" ]]; then
  download \
    "https://github.com/vectorgrp/sil-kit-fmu-importer/releases/download/v${IMPORTER_VERSION}/SilKitFmuImporter-${IMPORTER_VERSION}-xPlatform-x64.zip" \
    "$tmp/importer.zip" \
    "6e65344db0e85bbc4ba6ff55c8bf68a0e415270187b4c5422ce4f9d1d00bafd7"
  rm -rf "$DEST/fmu-importer"
  mkdir -p "$DEST/fmu-importer"
  unzip -q "$tmp/importer.zip" -d "$DEST/fmu-importer"
  importer_bin="$(find "$DEST/fmu-importer" -type f -name FmuImporter -print -quit)"
  chmod +x "$importer_bin" || true
fi

echo "SIL Kit registry: $(find "$DEST/sil-kit" -type f -name sil-kit-registry -print -quit)"
echo "FMU Importer:     $importer_bin"
echo "This machine also needs the .NET 10 runtime. Check with: dotnet --list-runtimes"
