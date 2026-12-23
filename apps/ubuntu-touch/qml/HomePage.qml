import QtQuick 2.4
import QtGraphicalEffects 1.0
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "components"
import "js/api.js" as Api
import "js/Emoji.js" as Emoji
import "js/Translation.js" as Translation

Page {
    id: page
    property var app
    readonly property var snapshot: app.dbState
    readonly property var profile: snapshot.profile || {}
    readonly property bool ready: snapshot.seq > 0 && menu.count > 0
    readonly property bool refreshing: app.syncing || !!snapshot.sync.running
    function edit(group, item, removing) {
        PopupUtils.open(Qt.resolvedUrl('components/StructureDialog.qml'), page,
                        {app:app, group:group, item:item || null, removing:!!removing})
    }
    function toggle(id) {
        var ids = (snapshot.settings.collapsedGroups || []).slice()
        var i = ids.indexOf(id)
        if (i >= 0) ids.splice(i, 1)
        else ids.push(id)
        app.request('PATCH', '/settings', {collapsedGroups:ids})
    }
    header: PageHeader {
        id: bar
        title: page.app.tr('lists')
        trailingActionBar.actions: [
            Action { text: page.app.tr('sync'); iconName: 'reload'; enabled: !page.refreshing; onTriggered: page.app.sync() },
            Action { text: page.app.tr('settings'); iconName: 'settings'; onTriggered: page.app.openPage('SettingsPage.qml', {}) }
        ]
    }
    ListView {
        id: menu
        anchors { left: parent.left; right: parent.right; top: bar.bottom; bottom: footer.top }
        clip: true
        model: Api.sidebar(page.snapshot)
        PullToRefresh { target: menu; refreshing: page.refreshing; onRefresh: page.app.sync() }
        header: ListItem {
            id: caller
            width: menu.width
            height: units.gu(11)
            onClicked: PopupUtils.open(Qt.resolvedUrl('components/ProfileDialog.qml'), caller, {app:page.app})
            Item {
                id: portrait
                anchors { left: parent.left; leftMargin: units.gu(2); verticalCenter: parent.verticalCenter }
                width: units.gu(7); height: width
                Image {
                    id: avatar
                    anchors.fill: parent
                    source: page.profile.avatarUrl || ''
                    sourceSize.width: portrait.width * 2
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: false
                }
                Image {
                    id: fallback
                    anchors.fill: parent
                    source: '../assets/avatar-default.png'
                    visible: false
                }
                Rectangle { id: mask; anchors.fill: parent; radius: width / 2; visible: false }
                OpacityMask { anchors.fill: parent; source: avatar.status === Image.Ready ? avatar : fallback; maskSource: mask }
            }
            Column {
                anchors { left: portrait.right; right: parent.right; margins: units.gu(2); verticalCenter: parent.verticalCenter }
                Label {
                    width: parent.width; textFormat: Text.PlainText; elide: Text.ElideRight
                    text: page.profile.name || 'MacroHard Todo'; fontSize: 'large'; font.bold: true
                }
                Label {
                    width: parent.width; textFormat: Text.PlainText; elide: Text.ElideRight; fontSize: 'small'
                    color: page.snapshot.sync.error ? theme.palette.normal.negative : theme.palette.normal.backgroundSecondaryText
                    text: page.app.tr(page.refreshing ? 'syncing' : page.snapshot.sync.error ? 'failed' :
                            !page.snapshot.settings.webdavUrl ? 'local' : page.snapshot.settings.lastSyncAt ? 'synced' : 'ready') +
                          (page.profile.subtitle ? ' · ' + page.profile.subtitle : '')
                }
            }
        }
        delegate: ListItem {
            id: row
            width: menu.width; height: units.gu(6.5)
            property var entry: modelData
            property var entity: entry.item || {}
            property bool group: !!entry.group
            property string accent: page.snapshot.settings.showListAccentDots !== false ? Emoji.accent(entity) : ''
            onClicked: {
                if (group) page.toggle(entity.id)
                else page.app.showTasks(entry.smart || '', entity.id || '')
            }
            leadingActions: ListItemActions {
                actions: Action {
                    text: page.app.tr('remove'); iconName: 'delete'
                    visible: !row.entry.smart && row.entity.id !== 'list_default'
                    onTriggered: page.edit(row.group, row.entity, true)
                }
            }
            trailingActions: ListItemActions {
                actions: Action {
                    text: page.app.tr('edit'); iconName: 'edit'; visible: !row.entry.smart
                    onTriggered: page.edit(row.group, row.entity, false)
                }
            }
            Label {
                id: glyph
                anchors { left: parent.left; leftMargin: units.gu(row.entry.nested ? 4 : 1.5); verticalCenter: parent.verticalCenter }
                width: units.gu(4); horizontalAlignment: Text.AlignHCenter
                textFormat: Text.PlainText; maximumLineCount: 1; elide: Text.ElideRight
                fontSize: 'large'; color: theme.palette.normal.activity
                text: row.entry.smart ? Emoji.symbols[row.entry.smart] : row.group ? (row.entry.folded ? '▸' : '▾') :
                      (row.entity.theme || {}).emoji || '☰'
            }
            Label {
                anchors { left: glyph.right; right: tail.left; margins: units.gu(1); verticalCenter: parent.verticalCenter }
                text: row.entry.smart ? page.app.tr(row.entry.smart) : Translation.listName(page.app.language, row.entity)
                textFormat: Text.PlainText; elide: Text.ElideRight; font.bold: row.group
            }
            Row {
                id: tail
                anchors { right: parent.right; rightMargin: units.gu(1.5); verticalCenter: parent.verticalCenter }
                spacing: units.gu(1)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.gu(1.2); height: width; radius: width / 2
                    color: row.accent || 'transparent'; visible: !!row.accent
                }
                Badge { count: row.entry.count || 0; anchors.verticalCenter: parent.verticalCenter }
                AbstractButton {
                    visible: !row.entry.smart
                    width: units.gu(4); height: units.gu(5)
                    Accessible.name: page.app.tr('edit')
                    Label { anchors.centerIn: parent; text: '⋯' }
                    onClicked: page.edit(row.group, row.entity, false)
                }
            }
        }
    }
    Row {
        id: footer
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: units.gu(1) }
        spacing: units.gu(1)
        enabled: page.ready
        Button { width: (parent.width-parent.spacing)/2; text: '+ ' + page.app.tr('newList'); onClicked: page.edit(false) }
        Button { width: (parent.width-parent.spacing)/2; text: '+ ' + page.app.tr('newGroup'); onClicked: page.edit(true) }
    }
}
