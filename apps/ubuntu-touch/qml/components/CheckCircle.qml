import QtQuick 2.4
import Ubuntu.Components 1.3

AbstractButton {
    id: button
    property bool done: false
    width: units.gu(6)
    height: width
    Rectangle {
        anchors.centerIn: parent
        width: units.gu(2.8); height: width; radius: width / 2
        border.width: units.dp(2)
        border.color: button.done ? theme.palette.normal.positive : theme.palette.normal.backgroundSecondaryText
        color: button.done ? border.color : 'transparent'
        Label { anchors.centerIn: parent; visible: button.done; text: '✓'; color: theme.palette.normal.positiveText }
    }
}
