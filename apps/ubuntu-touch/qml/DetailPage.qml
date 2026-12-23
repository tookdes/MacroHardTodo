import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "components"
import "js/Forms.js" as Forms
import "js/api.js" as Api

Page {
    id: page
    property var app
    property string taskId
    property var task: ({})
    property var lists: app && app.dbState ? app.dbState.lists || [] : []
    property var alarms: Forms.reminders(task)
    readonly property bool isEvent: task.kind === 'event'
    readonly property bool readOnlySchedule: isEvent || !!task.startDate
    property string path: '/tasks/' + encodeURIComponent(taskId)
    property int seq: app && app.dbState ? app.dbState.seq || 0 : 0
    property int revision: 0
    property bool ready: false
    property bool missing: false
    property bool loadingText: false
    property var draft: ({})
    property var client: Api.pageClient(app)
    property var writer
    property bool saving: false
    property bool leaving: false
    property bool deleting: false
    function tr(key) { return Forms.t(app && app.language, key) }
    function reload() {
        if (!ready || deleting) return
        var version = ++revision
        client.request('GET', path, null, function(result) {
            if (version !== revision || deleting) return
            missing = false
            task = result
            // Polling or editing a date must never replace an unsaved keystroke.
            loadingText = true
            if (draft.title === undefined && !titleField.activeFocus) titleField.text = result.title
            if (draft.notes === undefined && !notes.activeFocus) notes.text = result.notes || ''
            loadingText = false
        }, function(code) {
            if (version !== revision || deleting) return
            if (code === 'NOT_FOUND') task = {}
            if (!task.id) missing = true
        })
    }
    function edit(key, value) {
        if (loadingText || !task.id || deleting) return
        draft[key] = value
        debounce.restart()
    }
    function flush() {
        if (!ready || deleting || saving) return
        debounce.stop()
        if (!Object.keys(draft).length) {
            if (leaving) app.back(page)
            return
        }
        if (draft.title !== undefined && !draft.title.trim()) {
            loadingText = true
            titleField.text = task.title
            loadingText = false
            delete draft.title
            if (!Object.keys(draft).length) { if (leaving) app.back(page); return }
        }
        saving = true
        var version = ++revision
        writer.flush(function(result) {
            // A later GET may already contain a new date, step or remote edit.
            if (version === revision) task = result
            else if (!leaving) reload()
            saving = false
            if (leaving || Object.keys(draft).length) flush()
        }, function() { saving = false; leaving = false })
    }
    function patch(body) {
        ++revision
        client.request('PATCH', path, body, function() {
            if (body.completed) page.app.playDone(false)
            page.reload()
        })
    }
    function child(method, route, body) {
        client.request(method, route, body, function() {
            if (body.completed) page.app.playDone(true)
            page.reload()
        })
    }
    function remove(route) {
        if (route === path) { deleting = true; debounce.stop() }
        client.request('DELETE', route, {}, function() {
            if (route === path) page.app.back(page)
            else page.reload()
        }, function() { deleting = false; flush() })
    }
    function confirmRemove(route) {
        if ((app.dbState.settings || {}).confirmBeforeDelete === false) remove(route)
        else PopupUtils.open(confirmDialog, page, {app:page.app, route:route})
    }
    function pick(caller, timeOnly) {
        PopupUtils.open(Qt.resolvedUrl('components/DatePickerDialog.qml'), caller, {
            app:app, title:tr(timeOnly ? 'time' : 'due'), timeOnly:timeOnly,
            initial:Forms.localDate(task.dueDate, task.dueTime), allowClear:timeOnly || (!isEvent && !task.recurrence),
            accepted:function(d) {
                if (timeOnly) page.patch({dueTime:d ? Forms.clock(d) : null})
                else page.patch({dueDate:d ? Forms.dateKey(d) : null})
            }
        })
    }
    function changeReminders(items) {
        var body = Forms.reminderPatch(items)
        if (body) patch(body)
        else app.notify(tr('unknown'))
    }
    function reminder(caller, position) {
        if (!Forms.reminderPatch(alarms)) { app.notify(tr('unknown')); return }
        var anchor = task.startDate || task.dueDate
        PopupUtils.open(Qt.resolvedUrl('components/ReminderDialog.qml'), caller, {
            app:app, initial:alarms[position] || {}, relativeAllowed:!!anchor,
            anchor:anchor ? Forms.localDate(anchor, task.startDate ? task.startTime : task.dueTime) : new Date(Date.now()+3600000),
            accepted:function(r) {
                var next = page.alarms.slice()
                next[position < 0 ? next.length : position] = r
                page.changeReminders(next)
            }
        })
    }
    Component.onCompleted: {
        writer = Forms.textWriter(app, path, draft)
        ready = true
        reload()
    }
    Component.onDestruction: {
        client.close()
        if (writer) writer.detach(deleting)
    }
    onSeqChanged: reload()
    onVisibleChanged: if (!visible && ready && !leaving) flush()
    Timer { id: debounce; interval: 450; onTriggered: page.flush() }
    Connections {
        target: Qt.application
        onStateChanged: if (Qt.application.state !== Qt.ApplicationActive) page.flush()
    }
    header: PageHeader {
        title: page.tr(page.isEvent ? 'event' : 'detail')
        leadingActionBar.actions: Action {
            iconName: 'back'; text: page.tr('back')
            enabled: !page.leaving
            onTriggered: { page.leaving = true; page.flush() }
        }
        trailingActionBar.actions: Action {
            iconName: 'delete'; text: page.tr('remove'); enabled: !!page.task.id && !page.deleting
            onTriggered: page.confirmRemove(page.path)
        }
    }
    Button { visible: page.missing; anchors.centerIn: parent; text: page.tr('retry'); onClicked: page.reload() }
    Flickable {
        anchors { fill: parent; topMargin: page.header.height }
        visible: !!page.task.id
        enabled: !page.leaving && !page.deleting
        contentHeight: form.height + units.gu(3)
        clip: true
        Column {
            id: form
            width: parent.width
            Item { width: 1; height: units.gu(1) }
            TextField {
                id: titleField
                x: units.gu(2); width: parent.width - 2*x
                placeholderText: page.tr('title')
                onTextChanged: page.edit('title', text)
                onActiveFocusChanged: if (!activeFocus) page.flush()
                onAccepted: { page.forceActiveFocus(); page.flush() }
            }
            FormSwitch { visible: !page.isEvent; caption: page.tr('completed'); current: !!page.task.completed; onToggled: page.patch({completed:nextValue}) }
            FormSwitch { caption: page.tr('important'); current: page.task.importance === 'high'; onToggled: page.patch({importance:nextValue ? 'high' : 'normal'}) }
            FormSwitch { caption: page.tr('myday'); current: page.task.myDay === Forms.dateKey(new Date()); onToggled: page.patch({myDay:nextValue ? Forms.dateKey(new Date()) : null}) }
            FormRow {
                caption: page.tr('move')
                options: page.lists.map(function(list) { return Forms.listName(page.app.language, list) })
                value: options[page.lists.map(function(list) { return list.id }).indexOf(page.task.listId)] || ''
                onChosen: page.patch({listId:page.lists[position].id})
            }
            Column {
                width: parent.width
                visible: !page.isEvent
                Repeater {
                    model: (page.task.steps || []).slice().sort(function(a,b) { return a.order-b.order })
                    ListItem {
                        id: stepRow
                        property string route: page.path + '/steps/' + encodeURIComponent(modelData.id)
                        height: units.gu(6)
                        leadingActions: ListItemActions { actions: Action { iconName: 'delete'; text: page.tr('remove'); onTriggered: page.confirmRemove(stepRow.route) } }
                        CheckBox {
                            id: stepCheck
                            anchors { left: parent.left; leftMargin: units.gu(2); verticalCenter: parent.verticalCenter }
                            checked: !!modelData.completed
                            onClicked: page.child('PATCH', stepRow.route, {completed:checked})
                        }
                        Label {
                            anchors { left: stepCheck.right; right: parent.right; margins: units.gu(2); verticalCenter: parent.verticalCenter }
                            textFormat: Text.PlainText
                            text: modelData.title
                            elide: Text.ElideRight
                            font.strikeout: !!modelData.completed
                        }
                        onClicked: PopupUtils.open(renameDialog, page, {app:page.app, route:route, original:modelData.title})
                    }
                }
                TextField {
                    id: newStep
                    x: units.gu(2); width: parent.width - 2*x
                    placeholderText: page.tr('step')
                    onAccepted: {
                        var sent = text
                        if (!sent.trim()) return
                        page.client.request('POST', page.path + '/steps', {title:sent}, function() {
                            if (newStep.text === sent) newStep.text = ''
                            page.reload()
                        })
                    }
                }
            }
            FormRow { visible: !!page.task.startDate; caption: page.tr('start'); value: (page.task.startDate || '') + ' ' + (page.task.startTime || '') }
            FormRow { enabled: !page.readOnlySchedule; caption: page.tr('due'); value: page.task.dueDate || page.tr('none'); onClicked: page.pick(page, false) }
            FormRow { enabled: !page.readOnlySchedule; visible: !!page.task.dueDate; caption: page.tr('time'); value: page.task.dueTime || page.tr('none'); onClicked: page.pick(page, true) }
            FormRow {
                visible: !page.isEvent
                caption: page.tr('repeatRule')
                value: page.tr((page.task.recurrence || {}).freq || 'none')
                onClicked: PopupUtils.open(Qt.resolvedUrl('components/RepeatDialog.qml'), page, {
                    app:page.app, rule:page.task.recurrence || {}, anchor:Forms.localDate(page.task.dueDate),
                    accepted:function(rule) { page.patch({recurrence:rule}) }
                })
            }
            Repeater {
                model: page.alarms
                FormRow {
                    caption: Forms.describe(page.app.language, modelData)
                    leadingActions: ListItemActions { actions: Action { iconName: 'delete'; text: page.tr('remove'); onTriggered: page.changeReminders(Forms.without(page.alarms, index)) } }
                    onClicked: page.reminder(page, index)
                }
            }
            FormRow { caption: '+  ' + page.tr('reminder'); onClicked: page.reminder(page, -1) }
            Flow {
                x: units.gu(2); width: parent.width - 2*x; spacing: units.gu(0.5)
                Repeater {
                    model: page.task.tags || []
                    Button { text: '#' + modelData + '  ×'; width: Math.min(implicitWidth, parent.width); onClicked: page.patch({tags:Forms.without(page.task.tags, index)}) }
                }
            }
            TextField {
                x: units.gu(2); width: parent.width - 2*x
                placeholderText: page.tr('tag')
                onAccepted: {
                    var next = Forms.tagsWith(page.task.tags, text)
                    if (next.length > (page.task.tags || []).length) page.patch({tags:next})
                    text = ''
                }
            }
            Repeater {
                model: page.task.attachments || []
                FormRow {
                    id: attachment
                    property string route: page.path + '/attachments/' + encodeURIComponent(modelData.id)
                    caption: modelData.name || modelData.id
                    leadingActions: ListItemActions { actions: Action { iconName: 'delete'; text: page.tr('remove'); onTriggered: page.confirmRemove(attachment.route) } }
                    onClicked: page.client.request('POST', route + '/open', {}, function(result) {
                        if (!Qt.openUrlExternally(result.url)) page.app.notify(page.tr('openFailed'))
                    })
                }
            }
            FormRow {
                caption: '+  ' + page.tr('attach')
                onClicked: PopupUtils.open(Qt.resolvedUrl('components/ContentHubPicker.qml'), page, {
                    app:page.app, endpoint:page.path + '/attachments', imported:function() { page.reload() }
                })
            }
            TextArea {
                id: notes
                x: units.gu(2); width: parent.width - 2*x; height: units.gu(16)
                placeholderText: page.tr('notes')
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                onTextChanged: page.edit('notes', text)
                onActiveFocusChanged: if (!activeFocus) page.flush()
            }
        }
    }
    Component {
        id: confirmDialog
        Dialog {
            id: confirm
            property var app
            property string route
            title: page.tr('confirm')
            Button { text: page.tr('remove'); color: theme.palette.normal.negative; onClicked: { page.remove(confirm.route); PopupUtils.close(confirm) } }
            Button { text: page.tr('cancel'); onClicked: PopupUtils.close(confirm) }
        }
    }
    Component {
        id: renameDialog
        Dialog {
            id: rename
            property var app
            property string route
            property string original
            title: page.tr('rename')
            TextField { id: renamed; text: rename.original }
            Button { text: page.tr('save'); enabled: !!renamed.text.trim(); onClicked: { page.child('PATCH', rename.route, {title:renamed.text}); PopupUtils.close(rename) } }
            Button { text: page.tr('cancel'); onClicked: PopupUtils.close(rename) }
        }
    }
}
