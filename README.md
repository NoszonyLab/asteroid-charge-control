# asteroid-charge-control

An app for [AsteroidOS](https://asteroidos.org) that stops charging the watch at 80, 85, 90 or 95 %.

| Limit on | Limit off |
|---|---|
| ![App with a limit of 90 %](docs/app.png) | ![App with the limit off](docs/app-off.png) |

The Wear OS version is [wear-charge-control](https://github.com/NoszonyLab/wear-charge-control).

## Requirements

A kernel with a charge limit in `/sys/class/power_supply/battery/`:

| Node | Meaning |
|---|---|
| `batt_full_capacity` | stop charging at this level; `100` means no limit |
| `batt_full_capacity_hyst` | resume charging this far below the limit |

Any kernel with both nodes will do. One that has them is
[gw4-kernel-4.19](https://github.com/NoszonyLab/gw4-kernel-4.19). Without them the app says so instead of
showing the controls.

## Install

Build the package as described below and install it on the watch:

```sh
opkg install asteroid-charge-control_*.ipk
```

The limit is 90 % until you pick another one in **Charge limit**. The button at the bottom turns it off
and on.

## How it works

`charge-controld` runs as root, started over D-Bus when the app asks for it. It stores the setting only
once the kernel has taken it, and writes it again at every boot, because the kernel does not have to keep
it. Charging resumes 5 % below the limit. Nothing runs in the background.

## Build

Add `layer/` to `bblayers.conf` of an AsteroidOS build and run:

```sh
bitbake asteroid-charge-control
```

The recipe builds the last commit on `main`. The package is in `tmp/deploy/ipk/`.

## License

GPL-3.0-or-later, see [`LICENSE.md`](LICENSE.md).
