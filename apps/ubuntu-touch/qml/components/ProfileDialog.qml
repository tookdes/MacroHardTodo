import QtQuick 2.4
import QtGraphicalEffects 1.0
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "../js/Forms.js" as Forms

Dialog {
    id: dialog
    property var app
    property var profile: app && app.dbState ? app.dbState.profile || {} : ({})
    property var original: ({})
    property bool busy: false
    function tr(key) { return Forms.t(app && app.language, key) }
    title: tr('profile')
    Component.onCompleted: {
        original = profile
        nickname.text = original.name || ''
        subtitleField.text = original.subtitle || ''
    }
    function save() {
        // Do not persist display fallbacks as overrides when an unrelated field changes.
        var patch = {}
        if (nickname.text !== (original.name || '')) patch.name = nickname.text.trim() || null
        if (subtitleField.text !== (original.subtitle || '')) patch.subtitle = subtitleField.text.trim() || null
        if (!Object.keys(patch).length) { PopupUtils.close(dialog); return }
        busy = true
        app.request('PATCH', '/profile', patch, function() { PopupUtils.close(dialog) }, function() { busy = false })
    }
    Item {
        width: parent.width
        height: units.gu(8)
        Image {
            id: picture
            anchors.centerIn: parent
            width: parent.height; height: width
            visible: false
            fillMode: Image.PreserveAspectCrop
            source: dialog.profile.avatarUrl || Qt.resolvedUrl('../../assets/avatar-default.png')
        }
        Image {
            id: fallback
            anchors.fill: picture
            visible: false
            source: Qt.resolvedUrl('../../assets/avatar-default.png')
        }
        Rectangle { id: mask; anchors.fill: picture; radius: width/2; visible: false }
        OpacityMask { anchors.fill: picture; source: picture.status === Image.Ready ? picture : fallback; maskSource: mask }
    }
    TextField { id: nickname; placeholderText: dialog.tr('name') }
    TextField { id: subtitleField; placeholderText: dialog.tr('subtitle') }
    FormRow {
        caption: dialog.tr('avatar')
        enabled: !dialog.busy
        onClicked: PopupUtils.open(Qt.resolvedUrl('ContentHubPicker.qml'), this, {app:dialog.app, avatar:true, endpoint:'/profile/avatar'})
    }
    FormRow {
        caption: dialog.tr('reset')
        enabled: !dialog.busy
        onClicked: {
            dialog.busy = true
            dialog.app.request('DELETE', '/profile/avatar', {}, function() { dialog.busy = false }, function() { dialog.busy = false })
        }
    }
    Row {
        width: parent.width
        spacing: units.gu(1)
        enabled: !dialog.busy
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('cancel'); onClicked: PopupUtils.close(dialog) }
        Button { width: (parent.width-parent.spacing)/2; text: dialog.tr('save'); onClicked: dialog.save() }
    }
}
