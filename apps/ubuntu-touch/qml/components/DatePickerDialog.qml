import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import Ubuntu.Components.Pickers 1.3
import "../js/Forms.js" as Forms

Dialog {
    id: dialog
    property var app
    property date initial: new Date()
    property bool timeOnly: false
    property bool allowClear: true
    property var accepted
    function tr(key) { return Forms.t(app && app.language, key) }
    function finish(value) {
        accepted(value)
        PopupUtils.close(dialog)
    }
    DatePicker {
        id: picker
        width: parent.width
        mode: dialog.timeOnly ? 'Hours|Minutes' : 'Years|Months|Days'
        minimum: new Date(Math.min(1970, dialog.initial.getFullYear()), 0, 1)
        maximum: new Date(Math.max(2100, dialog.initial.getFullYear()), 11, 31, 23, 59, 59)
        date: dialog.initial
    }
    Row {
        width: parent.width
        spacing: units.gu(1)
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('cancel'); onClicked: PopupUtils.close(dialog) }
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('save'); onClicked: dialog.finish(picker.date) }
    }
    Button { visible: dialog.allowClear; text: dialog.tr('clear'); onClicked: dialog.finish(null) }
}
