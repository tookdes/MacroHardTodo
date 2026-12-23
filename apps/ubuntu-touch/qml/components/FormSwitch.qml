import QtQuick 2.4
import Ubuntu.Components 1.3

ListItem {
    id: row
    property string caption
    property bool current
    signal toggled(bool nextValue)
    width: parent.width
    height: Math.max(units.gu(6), label.implicitHeight + units.gu(2))
    Label {
        id: label
        anchors { left: parent.left; right: toggle.left; verticalCenter: parent.verticalCenter; margins: units.gu(2) }
        text: row.caption
        wrapMode: Text.Wrap
    }
    Switch {
        id: toggle
        anchors { right: parent.right; rightMargin: units.gu(2); verticalCenter: parent.verticalCenter }
        checked: row.current
        onClicked: {
            row.toggled(checked)
            checked = Qt.binding(function() { return row.current })
        }
    }
    onClicked: toggled(!current)
}
