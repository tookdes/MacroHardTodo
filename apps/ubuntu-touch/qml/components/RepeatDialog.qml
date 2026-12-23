import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "../js/Forms.js" as Forms

Dialog {
    id: dialog
    property var app
    property var rule: ({})
    property var accepted
    property date anchor: new Date()
    property string freq: rule.freq || 'daily'
    property string basis: rule.basis || 'schedule'
    property string end: rule.endDate || ''
    property var days: rule.byWeekday || []
    function tr(key) { return Forms.t(app && app.language, key) }
    function save() {
        var monthly = freq === 'monthly' || freq === 'yearly'
        if (!interval.acceptableInput || (total.text && !total.acceptableInput) ||
                (monthly && !day.acceptableInput) || (freq === 'yearly' && !month.acceptableInput)) {
            app.notify(tr('invalid'))
            return
        }
        accepted(Forms.repeatPatch(freq, basis, interval.text, days, day.text, month.text, end, total.text))
        PopupUtils.close(dialog)
    }
    title: tr('repeatRule')
    Flickable {
        width: parent.width
        height: Math.min(form.height, units.gu(30))
        contentHeight: form.height
        clip: true
        Column {
            id: form
            width: parent.width
            spacing: units.gu(0.5)
            FormRow {
                property var keys: ['daily','weekly','monthly','yearly','cn_workday']
                caption: dialog.tr('repeatRule')
                value: dialog.tr(dialog.freq)
                options: Forms.labels(dialog.app.language, keys)
                onChosen: dialog.freq = keys[position]
            }
            FormRow {
                caption: dialog.tr('basis')
                value: dialog.tr(dialog.basis)
                options: Forms.labels(dialog.app.language, ['schedule','completion'])
                onChosen: dialog.basis = position ? 'completion' : 'schedule'
            }
            Row {
                width: parent.width
                Label { width: parent.width/2; text: dialog.tr('interval'); anchors.verticalCenter: parent.verticalCenter }
                TextField { id: interval; width: parent.width/2; text: String(dialog.rule.interval || 1); inputMethodHints: Qt.ImhDigitsOnly; validator: IntValidator { bottom: 1 } }
            }
            Flow {
                width: parent.width
                visible: dialog.freq === 'weekly'
                Repeater {
                    model: Forms.weekdays(dialog.app.language)
                    Button {
                        width: parent.width/4
                        text: (dialog.days.indexOf(index) >= 0 ? '✓' : '') + modelData
                        onClicked: {
                            var pos = dialog.days.indexOf(index)
                            dialog.days = pos < 0 ? dialog.days.concat([index]) : Forms.without(dialog.days, pos)
                        }
                    }
                }
            }
            Row {
                width: parent.width
                visible: dialog.freq === 'monthly' || dialog.freq === 'yearly'
                Label { width: parent.width/2; text: dialog.tr('anchorDay'); anchors.verticalCenter: parent.verticalCenter }
                TextField { id: day; width: parent.width/2; text: String(dialog.rule.anchorDay || dialog.anchor.getDate()); inputMethodHints: Qt.ImhDigitsOnly; validator: IntValidator { bottom: 1; top: 31 } }
            }
            Row {
                width: parent.width
                visible: dialog.freq === 'yearly'
                Label { width: parent.width/2; text: dialog.tr('anchorMonth'); anchors.verticalCenter: parent.verticalCenter }
                TextField { id: month; width: parent.width/2; text: String(1+(dialog.rule.anchorMonth === undefined ? dialog.anchor.getMonth() : dialog.rule.anchorMonth)); inputMethodHints: Qt.ImhDigitsOnly; validator: IntValidator { bottom: 1; top: 12 } }
            }
            TextField {
                id: total
                width: parent.width
                placeholderText: dialog.tr('total')
                text: dialog.rule.totalOccurrences ? String(dialog.rule.totalOccurrences) : ''
                validator: IntValidator { bottom: 1 }
                inputMethodHints: Qt.ImhDigitsOnly
            }
            FormRow {
                caption: dialog.tr('endDate')
                value: dialog.end || dialog.tr('none')
                onClicked: PopupUtils.open(Qt.resolvedUrl('DatePickerDialog.qml'), this, {
                    app:dialog.app, title:caption, initial:dialog.end ? Forms.localDate(dialog.end) : dialog.anchor,
                    accepted:function(d) { dialog.end = d ? Forms.dateKey(d) : '' }
                })
            }
        }
    }
    Row {
        width: parent.width
        spacing: units.gu(1)
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('cancel'); onClicked: PopupUtils.close(dialog) }
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('save'); onClicked: dialog.save() }
    }
    Button { visible: !!dialog.rule.freq; text: dialog.tr('clear'); onClicked: { dialog.accepted(null); PopupUtils.close(dialog) } }
}
