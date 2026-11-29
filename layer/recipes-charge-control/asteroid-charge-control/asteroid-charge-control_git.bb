HOMEPAGE = "https://github.com/NoszonyLab/asteroid-charge-control"
LICENSE = "GPL-3.0-or-later"
LIC_FILES_CHKSUM = "file://COPYING;md5=1ebbd3e34237af26da5dc08a4e440464"

SRC_URI = "${CHARGE_CONTROL_SRC_URI} \
           file://charge-controld.service \
           file://charge-control-apply.service \
           file://org.asteroidos.ChargeControl.service \
           file://org.asteroidos.ChargeControl.conf \
"
SRCREV = "${AUTOREV}"
PV = "0.1.0+git"

require recipes-asteroid/asteroid-apps/asteroid-app.inc
inherit systemd pkgconfig

# After the .inc, which sets its own.
SUMMARY = "Charge limit for AsteroidOS"

DEPENDS += "systemd"
RDEPENDS:${PN} += "nemo-qml-plugin-dbus"

OECMAKE_SOURCEPATH = "${S}/app"

SYSTEMD_SERVICE:${PN} = "charge-control-apply.service"

do_compile:append() {
    ${CC} ${CFLAGS} -Wall -Wextra ${LDFLAGS} -o ${B}/charge-controld ${S}/daemon/charge-controld.c \
        $(pkg-config --cflags --libs libsystemd)
}

do_install:append() {
    install -Dm 0755 ${B}/charge-controld ${D}${libexecdir}/charge-controld
    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/charge-controld.service ${UNPACKDIR}/charge-control-apply.service \
        ${D}${systemd_system_unitdir}/
    install -Dm 0644 ${UNPACKDIR}/org.asteroidos.ChargeControl.service \
        ${D}${datadir}/dbus-1/system-services/org.asteroidos.ChargeControl.service
    install -Dm 0644 ${UNPACKDIR}/org.asteroidos.ChargeControl.conf \
        ${D}${datadir}/dbus-1/system.d/org.asteroidos.ChargeControl.conf
}

FILES:${PN} += "${libexecdir} ${systemd_system_unitdir} ${datadir}/dbus-1"
