#!/bin/bash
# mkipk.sh <directory with control, postinst and so on> <root> <version> <output directory>
set -euo pipefail
meta=$1 root=$2 version=$3 out=$4
: "${STRIP:?}" "${SOURCE_DATE_EPOCH:?}"
work=$(mktemp -d)
mkdir -p "$work/control" "$out"
cp "$meta"/* "$work/control/"
sed -i "s/@VERSION@/$version/g" "$work/control/control"
chmod 755 "$work"/control/*
chmod 644 "$work/control/control"
find "$root" -type f -print0 | while IFS= read -r -d '' file; do
    # As in Yocto's packages: stripped, and libraries are executable.
    if [ "$(head -c 4 "$file" | tail -c 3)" = ELF ]; then
        "$STRIP" --strip-unneeded --remove-section=.comment --remove-section=.note "$file"
        chmod 755 "$file"
    fi
done
find "$root" -type d -exec chmod 755 {} +
# Without an entry for the directory itself, which would be the root of the watch.
pack() {
    find "$1" -mindepth 1 -maxdepth 1 -printf './%f\0' | LC_ALL=C sort -z |
        tar -C "$1" --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$SOURCE_DATE_EPOCH" \
            --null --no-unquote --files-from=- -c | gzip -n > "$2"
}
pack "$work/control" "$work/control.tar.gz"
pack "$root" "$work/data.tar.gz"
echo 2.0 > "$work/debian-binary"
field() { sed -n "s/^$1: //p" "$work/control/control"; }
file=$(field Package)_$(field Version | sed 's/^[0-9]*://')_$(field Architecture).ipk
(cd "$work" && ar -rcD package debian-binary control.tar.gz data.tar.gz)
mv "$work/package" "$out/$file"
