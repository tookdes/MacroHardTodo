import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3

ListItem {
    id: row
    property string caption
    property string value
    property var options: []
    signal chosen(int position)
    width: parent.width
    height: units.gu(6)
    Row {
        anchors.fill: parent
        anchors.leftMargin: units.gu(2)
        anchors.rightMargin: units.gu(2)
        Label {
            width: row.value ? parent.width * 0.52 : parent.width
            anchors.verticalCenter: parent.verticalCenter
            text: row.caption
            textFormat: Text.PlainText
            elide: Text.ElideRight
        }
        Label {
            width: parent.width * 0.48
            anchors.verticalCenter: parent.verticalCenter
            text: row.value
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            color: theme.palette.normal.activity
        }
    }
    onClicked: if (options.length) PopupUtils.open(menu, row)
    Component {
        id: menu
        Popover {
            id: popup
            Flickable {
                width: parent.width
                height: Math.min(choices.height, units.gu(30))
                contentHeight: choices.height
                clip: true
                Column {
                    id: choices
                    width: parent.width
                    Repeater {
                        model: row.options
                        ListItem {
                            height: units.gu(6)
                            Label {
                                anchors.centerIn: parent
                                width: parent.width - units.gu(4)
                                text: modelData
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                            }
                            onClicked: {
                                var position = index
                                PopupUtils.close(popup)
                                row.chosen(position)
                            }
                        }
                    }
                }
            }
        }
    }
}
