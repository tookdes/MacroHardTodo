import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "../js/Forms.js" as Forms

Dialog {
    id: dialog
    property var app
    property var accepted
    property var initial: ({})
    property date anchor: new Date()
    property bool relativeAllowed: false
    property string kind: initial.kind || 'absolute'
    property string day: Forms.dateKey(initial.at !== undefined ? new Date(initial.at) : anchor)
    property string time: initial.time || Forms.clock(initial.at !== undefined ? new Date(initial.at) : anchor)
    function tr(key) { return Forms.t(app && app.language, key) }
    title: tr('reminder')
    function pick(caller, clockOnly) {
        PopupUtils.open(Qt.resolvedUrl('DatePickerDialog.qml'), caller, {
            app:app, initial:Forms.localDate(day,time), timeOnly:clockOnly, allowClear:false,
            accepted:function(d) {
                if (clockOnly) dialog.time = Forms.clock(d)
                else dialog.day = Forms.dateKey(d)
            }
        })
    }
    function save() {
        if (kind === 'absolute') accepted({kind:kind, at:Forms.localDate(day,time).getTime()})
        else if (!/^-?\d{1,8}$/.test(amount.text)) { app.notify(tr('invalid')); return }
        else if (kind === 'offset') accepted({kind:kind, minutes:Number(amount.text)})
        else accepted({kind:kind, days:Number(amount.text), time:time})
        PopupUtils.close(dialog)
    }
    FormRow {
        visible: dialog.relativeAllowed
        property var keys: ['absolute','offset','dayOffset']
        options: Forms.labels(dialog.app.language, keys)
        caption: dialog.tr(dialog.kind)
        onChosen: dialog.kind = keys[position]
    }
    FormRow { visible: dialog.kind === 'absolute'; caption: dialog.day; onClicked: dialog.pick(this, false) }
    FormRow { visible: dialog.kind !== 'offset'; caption: dialog.time; onClicked: dialog.pick(this, true) }
    TextField {
        id: amount
        visible: dialog.kind !== 'absolute'
        inputMethodHints: Qt.ImhFormattedNumbersOnly
        text: dialog.kind === 'offset' ? String(dialog.initial.minutes === undefined ? -15 : dialog.initial.minutes) : String(dialog.initial.days || 0)
    }
    Label { visible: amount.visible; width: parent.width; wrapMode: Text.Wrap; text: dialog.tr('relative') }
    Row {
        width: parent.width
        spacing: units.gu(1)
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('cancel'); onClicked: PopupUtils.close(dialog) }
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('save'); onClicked: dialog.save() }
    }
}
