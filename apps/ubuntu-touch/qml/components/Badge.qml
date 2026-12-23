import QtQuick 2.4
import Ubuntu.Components 1.3

Rectangle {
    property int count: 0
    visible: count > 0
    width: Math.max(height, value.implicitWidth + units.gu(1.6))
    height: units.gu(2.8)
    radius: height / 2
    color: theme.palette.normal.base
    Label { id: value; anchors.centerIn: parent; text: parent.count; fontSize: 'small'; color: theme.palette.normal.baseText }
}
