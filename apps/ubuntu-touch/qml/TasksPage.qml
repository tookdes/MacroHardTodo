import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "components"
import "js/api.js" as Api
import "js/Translation.js" as Translation

Page {
    id: page
    property var app
    property string view: ''
    property string listId: ''
    property var tasks: []
    property var client: Api.pageClient(app)
    property var nextQuery: Api.latest()
    property bool loaded: false
    property bool creating: false
    readonly property var snapshot: app.dbState
    readonly property string viewKey: listId ? 'list:' + listId : 'smart:' + view
    readonly property int revision: snapshot.seq
    readonly property string today: revision ? Qt.formatDate(new Date(), 'yyyy-MM-dd') : ''
    readonly property bool refreshing: app.syncing || !!snapshot.sync.running
    readonly property string sortKey: (snapshot.settings.sortBy || {})[viewKey] || 'manual'
    readonly property var collapsed: Api.collapsedSections(snapshot.settings, viewKey, !!search.text.trim())
    readonly property var sorts: ['manual', 'due', 'added', 'alpha', 'importance']
    readonly property var names: {
        var result = {}
        snapshot.lists.forEach(function (l) { result[':' + l.id] = Translation.listName(app.language, l) })
        return result
    }
    function reload() {
        var current = nextQuery()
        app.request('GET', Api.tasksPath(view, listId, search.text, true), null, function (rows) {
            if (!current()) return
            tasks = rows
            loaded = true
        })
    }
    function toggleSection(section) {
        var keys = collapsed.slice()
        var i = keys.indexOf(section)
        if (i >= 0) keys.splice(i, 1)
        else keys.push(section)
        var patch = {}
        patch[viewKey] = keys
        app.request('PATCH', '/settings', {collapsedSections:patch})
    }
    property bool initialized: false
    onRevisionChanged: if (initialized) { nextQuery(); queryTimer.restart() }
    Component.onCompleted: { initialized = true; queryTimer.restart() }
    Component.onDestruction: { client.close(); nextQuery() }
    Timer { id: queryTimer; interval: 140; onTriggered: page.reload() }
    Timer {
        interval: 150; repeat: true
        running: page.loaded && (page.app.smoke || page.app.dump) && !page.app.reported
        onTriggered: if (!taskList.count || (taskList.currentItem && taskList.currentItem.item && taskList.contentHeight > 0))
                         page.app.report(page, page.tasks.length)
    }
    function create() {
        if (creating || !quick.text.trim()) return
        var original = quick.text
        var body = {title:original.trim()}
        if (listId) body.listId = listId
        else body.view = view
        creating = true
        client.request('POST', '/tasks', body, function () {
            creating = false
            if (quick.text === original) quick.text = ''
            quick.forceActiveFocus()
        }, function () { creating = false })
    }
    function patch(task, fields) {
        var main = app
        main.request('PATCH', '/tasks/' + encodeURIComponent(task.id), fields, function () {
            if (fields.completed) main.playDone(false)
        })
    }
    function remove(task) {
        if (snapshot.settings.confirmBeforeDelete === false) app.request('DELETE', '/tasks/' + encodeURIComponent(task.id), null)
        else PopupUtils.open(confirmDelete, page, {app:app, task:task})
    }
    function choose(task) {
        PopupUtils.open(selector, page, {app:app, task:task || null, lists:snapshot.lists.slice()})
    }
    function description(task) {
        var parts = []
        if (!listId && names[':' + task.listId]) parts.push(names[':' + task.listId])
        if (task.dueDate) parts.push((task.dueDate === today ? app.tr('today') : task.dueDate) + (task.dueTime ? ' ' + task.dueTime : ''))
        if (task.myDay === today) parts.push('☀')
        if (task.recurrence) parts.push('↻')
        if (task.reminderAt) parts.push('◷ ' + Qt.formatDateTime(new Date(task.reminderAt), 'M/d HH:mm'))
        if (task.steps.length) parts.push('✓ ' + task.steps.filter(function (s) { return s.completed }).length + '/' + task.steps.length)
        if (task.attachments.length) parts.push('📎 ' + task.attachments.length)
        if (task.tags && task.tags.length) parts.push('#' + task.tags.join(' #'))
        if (task.notes) parts.push(task.notes.split('\n')[0])
        return parts.join(' · ')
    }
    header: PageHeader {
        id: bar
        title: page.listId ? page.names[':' + page.listId] || page.app.tr('lists') : page.app.tr(page.view)
        trailingActionBar.actions: [
            Action {
                text: page.app.tr('search'); iconName: 'search'
                onTriggered: {
                    search.visible = !search.visible
                    if (search.visible) search.forceActiveFocus()
                    else search.text = ''
                }
            },
            Action { text: page.app.tr('sort'); iconName: 'sort-listitem'; onTriggered: page.choose(null) }
        ]
        extension: Sections {
            id: filters
            anchors { left: parent.left; right: parent.right; leftMargin: units.gu(1); bottom: parent.bottom }
            model: [page.app.tr('all'), page.app.tr('important'), page.app.tr('dated')]
        }
    }
    Column {
        id: tools
        anchors { left: parent.left; right: parent.right; top: bar.bottom; margins: units.gu(1) }
        TextField {
            id: search; width: parent.width; visible: false
            placeholderText: page.app.tr('search')
            onTextChanged: { page.nextQuery(); queryTimer.restart() }
        }
        Row {
            visible: page.view === 'myday' && page.snapshot.pendingRolloverCount > 0
            width: parent.width; spacing: units.gu(1)
            Button {
                width: parent.width * 0.66
                text: page.app.tr('rollover') + ' (' + (page.snapshot.pendingRolloverCount || 0) + ')'
                onClicked: page.app.request('POST', '/myday/rollover', {accept:true})
            }
            Button {
                width: parent.width * 0.34 - parent.spacing; text: page.app.tr('skip')
                onClicked: page.app.request('POST', '/myday/rollover', {accept:false})
            }
        }
    }
    ListView {
        id: taskList
        anchors { left: parent.left; right: parent.right; top: tools.bottom; bottom: composer.top }
        clip: true
        model: Api.filterRows(page.tasks, filters.selectedIndex, page.view === 'planned', page.collapsed, page.view === 'completed')
        PullToRefresh { target: taskList; refreshing: page.refreshing; onRefresh: page.app.sync() }
        Label { anchors.centerIn: parent; visible: page.loaded && !taskList.count; text: page.app.tr('empty') }
        delegate: Loader {
            width: taskList.width
            property var record: modelData
            sourceComponent: !record.id && record.heading ? heading : taskRow
        }
    }
    Component {
        id: heading
        ListItem {
            height: units.gu(5.5)
            onClicked: page.toggleSection(record.heading)
            Label {
                anchors { left: parent.left; right: parent.right; leftMargin: units.gu(2); rightMargin: units.gu(2); verticalCenter: parent.verticalCenter }
                text: (record.folded ? '▸  ' : '▾  ') + page.app.tr(record.heading) + ' (' + record.count + ')'
                font.bold: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: record.heading === 'overdue' ? theme.palette.normal.negative : theme.palette.normal.backgroundSecondaryText
            }
        }
    }
    Component {
        id: taskRow
        ListItem {
            id: row
            property var task: record
            readonly property bool eventTask: task.kind === 'event'
            readonly property bool starred: task.importance === 'high'
            function star() { page.patch(task, {importance:starred ? 'normal' : 'high'}) }
            height: units.gu(8)
            onClicked: page.app.openPage('DetailPage.qml', {taskId:task.id})
            leadingActions: ListItemActions {
                actions: Action { iconName: 'delete'; text: page.app.tr('remove'); onTriggered: page.remove(row.task) }
            }
            trailingActions: ListItemActions {
                actions: [
                    Action { iconName: 'starred'; text: page.app.tr('star'); onTriggered: row.star() },
                    Action {
                        iconName: 'day'; visible: !row.eventTask
                        text: page.app.tr(row.task.myDay === page.today ? 'unpin' : 'myday')
                        onTriggered: page.patch(row.task, {myDay:row.task.myDay === page.today ? null : page.today})
                    },
                    Action { iconName: 'folder'; text: page.app.tr('move'); onTriggered: page.choose(row.task) }
                ]
            }
            CheckCircle {
                id: check
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                visible: !row.eventTask; done: !!row.task.completed
                Accessible.name: page.app.tr('done')
                onClicked: page.patch(row.task, {completed:!done})
            }
            Label { anchors.centerIn: check; text: '◷'; visible: row.eventTask }
            Column {
                anchors { left: check.right; right: starButton.left; verticalCenter: parent.verticalCenter }
                spacing: units.gu(0.4)
                Label {
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                    text: row.task.title; font.strikeout: !!row.task.completed
                    color: row.task.completed ? theme.palette.normal.backgroundSecondaryText : theme.palette.normal.backgroundText
                }
                Label {
                    width: parent.width; visible: !!text; elide: Text.ElideRight; textFormat: Text.PlainText
                    fontSize: 'small'; text: page.description(row.task)
                    color: !row.eventTask && !row.task.completed && row.task.dueDate && row.task.dueDate < page.today ?
                           theme.palette.normal.negative : theme.palette.normal.backgroundSecondaryText
                }
            }
            AbstractButton {
                id: starButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: units.gu(6); height: width; Accessible.name: page.app.tr('star')
                Label {
                    anchors.centerIn: parent; text: row.starred ? '★' : '☆'; fontSize: 'x-large'
                    color: row.starred ? theme.palette.normal.activity : theme.palette.normal.backgroundSecondaryText
                }
                onClicked: row.star()
            }
        }
    }
    Row {
        id: composer
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: units.gu(1) }
        spacing: units.gu(1)
        height: page.view === 'completed' ? 0 : units.gu(5)
        visible: height > 0
        TextField {
            id: quick; width: parent.width - plus.width - parent.spacing
            placeholderText: page.app.tr('hint'); onAccepted: page.create()
        }
        Button {
            id: plus; width: units.gu(5); iconName: 'add'; Accessible.name: page.app.tr('add')
            enabled: !!quick.text.trim() && !page.creating; onClicked: page.create()
        }
    }
    Component {
        id: confirmDelete
        Dialog {
            id: confirm
            property var app
            property var task
            title: app.tr('deleteTask')
            Button {
                text: confirm.app.tr('remove'); color: theme.palette.normal.negative
                onClicked: {
                    confirm.app.request('DELETE', '/tasks/' + encodeURIComponent(confirm.task.id), null)
                    PopupUtils.close(confirm)
                }
            }
            Button { text: confirm.app.tr('cancel'); onClicked: PopupUtils.close(confirm) }
        }
    }
    Component {
        id: selector
        Dialog {
            id: dialog
            property var app
            property var task
            property var lists
            title: app.tr(task ? 'move' : 'sort')
            OptionSelector {
                id: choice
                model: dialog.task ? dialog.lists.map(function (l) { return Translation.listName(dialog.app.language, l) }) :
                                     page.sorts.map(function (key) { return dialog.app.tr(key) })
                selectedIndex: dialog.task ? dialog.lists.map(function (l) { return l.id }).indexOf(dialog.task.listId) : page.sorts.indexOf(page.sortKey)
                expanded: true
            }
            Button {
                text: dialog.app.tr('save'); enabled: choice.selectedIndex >= 0
                onClicked: {
                    if (dialog.task) page.patch(dialog.task, {listId:dialog.lists[choice.selectedIndex].id})
                    else {
                        var patch = {}
                        patch[page.viewKey] = page.sorts[choice.selectedIndex]
                        dialog.app.request('PATCH', '/settings', {sortBy:patch})
                    }
                    PopupUtils.close(dialog)
                }
            }
            Button { text: dialog.app.tr('cancel'); onClicked: PopupUtils.close(dialog) }
        }
    }
}
