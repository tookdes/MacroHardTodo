import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "../js/Forms.js" as Forms

Dialog {
    id: dialog
    property var app
    property bool avatar: false
    property string endpoint
    property string fallbackPath
    property var imported
    property bool fallback: false
    property bool busy: false
    property var picker
    function tr(key) { return Forms.t(app && app.language, key) }
    title: tr(avatar ? 'avatar' : 'attach')
    function closePicker() {
        if (picker && picker.transfer) picker.transfer.finalize()
        PopupUtils.close(dialog)
    }
    function send(path) {
        if (!path || busy) return
        busy = true
        // Keep the ContentHub temporary file alive until the bridge has copied it.
        app.request('POST', endpoint, {path:path}, function() {
            if (imported) imported()
            closePicker()
        }, function() {
            busy = false
            if (!fallback) closePicker()
        })
    }
    Item {
        id: host
        width: parent.width
        height: units.gu(28)
        visible: !dialog.fallback
        enabled: !dialog.busy
    }
    ActivityIndicator { running: dialog.busy; visible: running }
    TextField { id: pathField; visible: dialog.fallback; placeholderText: dialog.tr('path'); text: dialog.fallbackPath }
    Button { visible: dialog.fallback; enabled: !dialog.busy && !!pathField.text.trim(); text: dialog.tr('save'); onClicked: dialog.send(pathField.text.trim()) }
    Button { enabled: !dialog.busy; text: dialog.tr('cancel'); onClicked: dialog.closePicker() }
    Component.onCompleted: {
        if (fallbackPath) { fallback = true; return }
        // Offscreen desktops need not have Ubuntu.Content installed.
        try {
            picker = Qt.createQmlObject([
                'import QtQuick 2.4', 'import Ubuntu.Content 1.3',
                'ContentPeerPicker {',
                '  id: peers; anchors.fill: parent',
                '  property var transfer',
                '  handler: ContentHandler.Source',
                '  contentType: dialog.avatar ? ContentType.Pictures : ContentType.All',
                '  onCancelPressed: dialog.closePicker()',
                '  onPeerSelected: {',
                '    peer.selectionType = ContentTransfer.Single',
                '    transfer = peer.request()',
                '  }',
                '  Connections {',
                '    target: peers.transfer || null',
                '    onStateChanged: {',
                '      var t = peers.transfer',
                '      if (t.state === ContentTransfer.Charged && t.items.length) dialog.send(t.items[0].url.toString())',
                '      else if (t.state === ContentTransfer.Aborted || t.state === ContentTransfer.Error) dialog.closePicker()',
                '    }',
                '  }',
                '}'
            ].join('\n'), host, 'NativePeers.qml')
        } catch (error) { fallback = true }
    }
}
