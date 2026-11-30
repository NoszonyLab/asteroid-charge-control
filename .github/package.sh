#!/bin/bash
# package.sh <output directory>: the package, built with the SDK
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=.github/actions/sdk/env.sh
. "$ASTEROID_SDK_ENV"

layer=layer/recipes-charge-control/asteroid-charge-control
version=$(sdk_version $layer/asteroid-charge-control_git.bb)
root=$sdk_work/root
sdk_cmake app "$sdk_work/app" "$root"
# shellcheck disable=SC2046
sdk_cc -Wall -Wextra -o "$sdk_work/charge-controld" daemon/charge-controld.c $(pkg-config --cflags --libs libsystemd)
install -Dm 755 "$sdk_work/charge-controld" "$root/usr/libexec/charge-controld"
install -Dm 644 -t "$root/usr/lib/systemd/system" $layer/files/charge-controld.service $layer/files/charge-control-apply.service
install -Dm 644 -t "$root/usr/share/dbus-1/system-services" $layer/files/org.asteroidos.ChargeControl.service
install -Dm 644 -t "$root/usr/share/dbus-1/system.d" $layer/files/org.asteroidos.ChargeControl.conf
install -d "$root/usr/lib/systemd/system-preset"
echo "enable charge-control-apply.service" > "$root/usr/lib/systemd/system-preset/98-asteroid-charge-control.preset"
sdk_text "$root" asteroid-charge-control COPYING
sdk_ipk .github/packages/asteroid-charge-control "$root" "$version" "$1"
