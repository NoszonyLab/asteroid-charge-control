#!/bin/bash
# install.sh <directory>: the SDK of AsteroidOS and the development packages it lacks, as pinned in sdk.lock
set -euo pipefail
here=$(dirname "$(realpath "$0")") dir=$1
lock=$here/sdk.lock
name=oecore-meta-toolchain-qt6-x86_64-armv7vehf-neon-sturgeon-toolchain-nodistro.0.sh
tmp=$(mktemp -d)
sdk=$(awk '$1 == "sdk" {print $2}' "$lock")
ok=
mapfile -t urls < <(awk '$1 == "url" {print $2}' "$lock")
for url in "${urls[@]}"; do
    if ! curl -fsSL --retry 3 -o "$tmp/sdk.sh" "$url/$name"; then
        echo "$url/$name cannot be downloaded." >&2
    elif ! echo "$sdk  $tmp/sdk.sh" | sha512sum -c --status; then
        echo "$url/$name is not the pinned one any more." >&2
    else
        ok=1
        break
    fi
done
if [ -z "$ok" ]; then
    echo "No source for the SDK left: update sdk.lock." >&2
    exit 1
fi
sh "$tmp/sdk.sh" -y -d "$dir"
rm "$tmp/sdk.sh"
sysroot=$dir/sysroots/armv7vehf-neon-oe-linux-gnueabi
feed=$(awk '$1 == "feed" {print $2}' "$lock")
awk '$1 == "ipk" {print $2, $3}' "$lock" | while read -r sum file; do
    if ! curl -fsSL --retry 3 -o "$tmp/$file" "$feed/${file//+/%2B}" ||
        ! echo "$sum  $tmp/$file" | sha256sum -c --status; then
        echo "$feed/$file is gone or not the pinned one any more: update sdk.lock." >&2
        exit 1
    fi
    mkdir "$tmp/unpacked"
    (cd "$tmp/unpacked" && ar x "$tmp/$file")
    tar -C "$sysroot" -xf "$tmp"/unpacked/data.tar.*
    rm -r "$tmp/unpacked"
done
install -m 755 "$sysroot/usr/bin/asteroid-generate-desktop" "$dir/sysroots/x86_64-oesdk-linux/usr/bin/"
# What the cache need not hold.
find "$dir/sysroots" -type d -name .debug -prune -exec rm -r {} +
rm -r "$sysroot/usr/src"
# Qt's CMake files want the static libraries to exist, nothing links them.
find "$sysroot/usr/lib" -name 'libQt6*.a' -exec truncate -s 0 {} +
