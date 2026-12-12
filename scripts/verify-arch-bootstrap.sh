#!/usr/bin/env bash
# Arch Linux ARM official build key; see https://archlinuxarm.org/about/downloads
set -euo pipefail
HERE="$(cd -- "$(dirname -- "$0")" && pwd)"
url="$1"
archive="$2"
[[ "$url" == https://* ]] || { echo "HTTPS bootstrap URL required" >&2; exit 1; }
mkdir -p "$(dirname -- "$archive")"
tmp="$(mktemp -d "$(dirname -- "$archive")/.arch-verify.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
export GNUPGHOME="$tmp/gnupg"
mkdir -m 0700 "$GNUPGHOME"
key="$HERE/archlinuxarm-builder.asc"
fingerprint="$(gpg --batch --with-colons --show-keys "$key" | awk -F: '$1=="pub"{p=1; next} p && $1=="fpr"{print $10; p=0}')"
[[ "$fingerprint" = 68B3537F39A313B3E574D06777193F152BDBE6A6 ]] || { echo "Unexpected Arch Linux ARM signing key" >&2; exit 1; }
gpg --batch --dearmor --output "$tmp/keyring.gpg" "$key"
if [[ ! -s "$archive" || ! -s "$archive.sig" ]]; then
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$tmp/rootfs.tar.gz" "$url"
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$tmp/rootfs.tar.gz.sig" "$url.sig"
  gpgv --keyring "$tmp/keyring.gpg" "$tmp/rootfs.tar.gz.sig" "$tmp/rootfs.tar.gz"
  mv -f "$tmp/rootfs.tar.gz" "$archive"
  mv -f "$tmp/rootfs.tar.gz.sig" "$archive.sig"
else
  gpgv --keyring "$tmp/keyring.gpg" "$archive.sig" "$archive"
fi
sha256sum "$archive"
