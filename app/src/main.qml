import QtQuick
import org.asteroid.controls
import org.asteroid.utils
import Nemo.DBus 2.0

Application {
    id: app

    centerColor: "#2E7D4F"
    outerColor: "#04140B"

    readonly property var limits: [80, 85, 90, 95]
    readonly property int noLimit: 100

    // Nothing until the first answer.
    property var battery: null
    property string problem: ""
    property bool awake: Qt.application.active
    property bool limited: battery !== null && battery.limit !== noLimit
    // What turning the limit on goes back to.
    property int lastLimit: 90

    onAwakeChanged: if (awake) refresh()

    function refresh() {
        service.typedCall("GetState", [], function (json) {
            battery = JSON.parse(json)
            if (limited)
                lastLimit = battery.limit
        }, function (error, message) {
            console.warn("charge-control:", message || error)
            battery = null
            problem = message || error
        })
    }

    function set(limit) {
        service.typedCall("SetLimit", [{ "type": "u", "value": limit }], function () {
            problem = ""
            refresh()
        }, function (error, message) {
            console.warn("charge-control:", message || error)
            //% "The setting could not be changed."
            problem = qsTrId("id-failed")
            refresh()
        })
    }

    function stateText(state) {
        switch (state) {
        case "paused":
            //% "charging paused"
            return qsTrId("id-paused")
        case "charging":
            //% "charging"
            return qsTrId("id-charging")
        case "full":
            //% "full"
            return qsTrId("id-full")
        case "plugged":
            //% "on the charger"
            return qsTrId("id-plugged")
        default:
            //% "not charging"
            return qsTrId("id-not-charging")
        }
    }

    DBusInterface {
        id: service
        bus: DBus.SystemBus
        service: "org.asteroidos.ChargeControl"
        path: "/org/asteroidos/ChargeControl"
        iface: "org.asteroidos.ChargeControl1"
    }

    Timer {
        interval: 5000
        repeat: true
        running: app.awake
        onTriggered: app.refresh()
    }

    Component.onCompleted: refresh()

    StatusPage {
        visible: app.battery === null || !app.battery.supported
        icon: app.battery === null && app.problem === "" ? "ios-sync" : "ios-battery-dead"
        text: {
            if (app.battery !== null) {
                //% "<h3>No limit</h3>This kernel has no charge limit."
                return qsTrId("id-unsupported")
            }
            if (app.problem !== "") {
                //% "<h3>No answer</h3>The service does not run."
                return qsTrId("id-no-service")
            }
            return ""
        }
    }

    Item {
        anchors.fill: parent
        visible: app.battery !== null && app.battery.supported

        Label {
            id: level
            anchors.horizontalCenter: parent.horizontalCenter
            y: Dims.h(10)
            font.pixelSize: Dims.l(17)
            text: app.battery !== null ? app.battery.capacity + "%" : ""
        }

        Label {
            id: state
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: level.bottom
            font.pixelSize: Dims.l(5.5)
            opacity: 0.8
            text: app.battery !== null ? app.stateText(app.battery.state) : ""
        }

        Grid {
            id: grid
            anchors.horizontalCenter: parent.horizontalCenter
            y: Dims.h(42)
            columns: 4
            spacing: Dims.w(2)

            Repeater {
                model: app.limits

                Rectangle {
                    readonly property bool chosen: app.battery !== null && app.battery.limit === modelData
                    width: Dims.l(18)
                    height: width
                    radius: width / 2
                    color: chosen ? "#ffffff" : "#33ffffff"
                    opacity: press.pressed ? 0.6 : 1

                    Label {
                        anchors.centerIn: parent
                        text: modelData
                        font.pixelSize: Dims.l(7)
                        color: parent.chosen ? "#04140B" : "#ffffff"
                    }

                    MouseArea {
                        id: press
                        anchors.fill: parent
                        onClicked: app.set(modelData)
                    }
                }
            }
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: grid.bottom
            anchors.topMargin: Dims.h(3)
            width: Dims.w(76)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.pixelSize: Dims.l(5)
            opacity: 0.8
            text: {
                if (app.problem !== "")
                    return app.problem
                if (app.battery !== null && !app.battery.applied) {
                    //% "The kernel does not have this setting."
                    return qsTrId("id-not-applied")
                }
                return app.limited
                       //% "Stops charging at %1%"
                       ? qsTrId("id-stops").arg(app.battery.limit)
                       //% "Charges to 100%"
                       : qsTrId("id-charges")
            }
        }

        IconButton {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Dims.h(5)
            width: Dims.l(17)
            iconName: app.limited ? "ios-battery-charging" : "ios-battery-full"
            opacity: app.limited ? 1 : 0.5
            onClicked: app.set(app.limited ? app.noLimit : app.lastLimit)
        }
    }
}
