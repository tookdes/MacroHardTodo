import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "../js/Emoji.js" as Emoji

Dialog {
    id: dialog
    property var app
    property bool group
    property var item
    property bool removing: false
    property bool busy: false
    property var groups: []
    property string accent: ''
    readonly property bool pinned: !!item && item.id === 'list_default'
    title: app.tr(removing ? (group ? 'deleteGroup' : 'deleteList') : item ? 'edit' : group ? 'newGroup' : 'newList')
    Component.onCompleted: {
        groups = app.dbState.groups.slice()
        if (!item) return
        nameField.text = item.name
        if (!group) {
            emoji.text = (item.theme || {}).emoji || ''
            accent = (item.theme || {}).accent || ''
            for (var i = 0; i < groups.length; ++i) if (groups[i].id === item.groupId) folder.selectedIndex = i + 1
        }
    }
    function submit() {
        var path = (group ? '/groups' : '/lists') + (item ? '/' + encodeURIComponent(item.id) : '')
        var body = {}
        if (!removing) {
            if (!item || nameField.text.trim() !== item.name) body.name = nameField.text.trim()
            if (!group) {
                var groupId = folder.selectedIndex > 0 ? groups[folder.selectedIndex-1].id : null
                if (!pinned && groupId !== (item && item.groupId || null)) body.groupId = groupId
                var original = item && item.theme || {}, patch = {}
                if (emoji.text.trim() !== (original.emoji || '')) patch.emoji = emoji.text.trim() || null
                if (accent !== (original.accent || '')) patch.accent = accent || null
                if (Object.keys(patch).length) body.theme = patch
            }
        }
        busy = true
        app.request(removing ? 'DELETE' : item ? 'PATCH' : 'POST', path, body,
                    function () { PopupUtils.close(dialog) }, function () { busy = false })
    }
    TextField { id: nameField; visible: !dialog.removing; placeholderText: dialog.app.tr('name') }
    OptionSelector {
        id: folder
        visible: !dialog.removing && !dialog.group && !dialog.pinned
        text: dialog.app.tr('group')
        model: [dialog.app.tr('none')].concat(dialog.groups.map(function (g) { return g.name }))
        selectedIndex: 0
    }
    TextField { id: emoji; visible: !dialog.removing && !dialog.group; placeholderText: dialog.app.tr('emoji') }
    Row {
        id: options
        visible: !dialog.removing && !dialog.group
        Repeater {
            model: Emoji.choices
            AbstractButton {
                width: options.width / Emoji.choices.length; height: units.gu(4)
                Label { anchors.centerIn: parent; text: modelData || '×'; fontSize: 'small' }
                onClicked: emoji.text = modelData
            }
        }
    }
    Row {
        id: paletteRow
        visible: !dialog.removing && !dialog.group
        Repeater {
            model: Emoji.colors
            AbstractButton {
                width: paletteRow.width / Emoji.colors.length; height: units.gu(4)
                Accessible.name: dialog.app.tr('accent') + ' ' + (modelData || dialog.app.tr('none'))
                Rectangle {
                    anchors.centerIn: parent; width: units.gu(2.8); height: width; radius: width / 2
                    color: modelData || 'transparent'
                    border.width: dialog.accent === modelData ? units.dp(2) : 0
                    border.color: theme.palette.normal.backgroundText
                    Label { anchors.centerIn: parent; text: modelData ? '' : '×' }
                }
                onClicked: dialog.accent = modelData
            }
        }
    }
    Button {
        enabled: !dialog.busy && (dialog.removing || !!nameField.text.trim())
        text: dialog.app.tr(dialog.removing ? 'remove' : 'save')
        color: dialog.removing ? theme.palette.normal.negative : theme.palette.normal.positive
        onClicked: dialog.submit()
    }
    Button {
        visible: !!dialog.item && !dialog.removing && !dialog.pinned
        enabled: !dialog.busy; text: dialog.app.tr('remove'); onClicked: dialog.removing = true
    }
    Button { enabled: !dialog.busy; text: dialog.app.tr('cancel'); onClicked: PopupUtils.close(dialog) }
}
