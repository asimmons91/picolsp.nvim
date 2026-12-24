#!/usr/bin/env bash
set -euo pipefail

# Download released PicoLSP server binaries used by the real-server integration
# tests: the plugin's pinned current server and the previous server release
# used to exercise compatibility fallback.
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

dest="${1:-test-bin}"
current_version="$(sed -n 's/^M.PINNED_SERVER_VERSION = "\(.*\)"$/\1/p' lua/picolsp/config.lua)"
if [ -z "$current_version" ]; then
  echo "could not read PINNED_SERVER_VERSION from lua/picolsp/config.lua" >&2
  exit 1
fi
old_version="0.4.0"

case "$(uname -s)" in
  Linux) goos="linux" ;;
  Darwin) goos="darwin" ;;
  *)
    echo "unsupported OS for download-test-servers.sh: $(uname -s)" >&2
    exit 1
    ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) goarch="amd64" ;;
  arm64 | aarch64) goarch="arm64" ;;
  *)
    echo "unsupported architecture for download-test-servers.sh: $(uname -m)" >&2
    exit 1
    ;;
esac

for version in "$current_version" "$old_version"; do
  dir="$dest/$version"
  mkdir -p "$dir"
  base="https://github.com/asimmons91/picolsp/releases/download/v${version}"
  asset="picolsp_${version}_${goos}_${goarch}.tar.gz"
  echo "Downloading PicoLSP ${version} (${goos}/${goarch})" >&2
  curl --fail --location --silent --show-error --output "$dir/checksums.txt" "$base/checksums.txt"
  curl --fail --location --silent --show-error --output "$dir/$asset" "$base/$asset"
  (
    cd "$dir"
    grep "  ${asset}$" checksums.txt > "$asset.sha256"
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum -c "$asset.sha256"
    else
      shasum -a 256 -c "$asset.sha256"
    fi
    tar -xzf "$asset"
  )
done
ln -sfn "$current_version" "$dest/current"
ln -sfn "$old_version" "$dest/old"
