import QtQuick 2.4
import Ubuntu.Components 1.3
import "components"
import "js/Forms.js" as Forms
import "js/api.js" as Api

Page {
    id: page
    property var app
    property var client: Api.pageClient(app)
    Component.onDestruction: client.close()
    property bool busy: false
    property bool loaded: false
    property bool encrypt: false
    property bool autoSync: false
    property bool insecure: false
    property bool forget: false
    function tr(key) { return Forms.t(app && app.language, key) }
    function load() {
        busy = true
        client.request('GET', '/sync/config', null, function(c) {
            url.text = c.webdavUrl
            user.text = c.webdavUser
            encrypt = c.webdavEncrypt
            autoSync = c.webdavAutoSyncOnChange
            insecure = c.webdavAllowInsecure
            loaded = true
            busy = false
        }, function() { busy = false })
    }
    function submit(action) {
        if (busy || !loaded) return
        busy = true
        var body = Forms.config(url.text, user.text, password.text, phrase.text, encrypt, autoSync, insecure, forget)
        function idle() { page.busy = false }
        client.request('PUT', '/sync/config', body, function() {
            password.text = ''
            phrase.text = ''
            forget = false
            if (!action) {
                idle()
                page.app.notify(page.tr('saved'))
                return
            }
            page.client.request('POST', '/sync/' + action, {}, function() {
                idle()
                page.app.notify(page.tr(action === 'test' ? 'tested' : 'synced'))
            }, idle)
        }, idle)
    }
    Component.onCompleted: load()
    header: PageHeader {
        title: page.tr('sync')
        leadingActionBar.actions: Action { iconName: 'back'; text: page.tr('back'); onTriggered: page.app.back(page) }
        trailingActionBar.actions: Action { iconName: 'ok'; text: page.tr('save'); enabled: page.loaded && !page.busy; onTriggered: page.submit('') }
    }
    ActivityIndicator { anchors.centerIn: parent; running: page.busy; z: 1 }
    Button { visible: !page.loaded && !page.busy; anchors.centerIn: parent; text: page.tr('retry'); onClicked: page.load() }
    Flickable {
        visible: page.loaded
        anchors { fill: parent; topMargin: page.header.height }
        contentHeight: form.height + units.gu(3)
        clip: true
        Column {
            id: form
            enabled: !page.busy
            x: units.gu(2)
            width: parent.width - 2*x
            spacing: units.gu(1)
            Item { width: 1; height: units.gu(1) }
            TextField { id: url; width: parent.width; placeholderText: page.tr('server'); inputMethodHints: Qt.ImhUrlCharactersOnly }
            TextField { id: user; width: parent.width; placeholderText: page.tr('user'); inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText }
            TextField { id: password; width: parent.width; placeholderText: page.tr('password'); echoMode: TextInput.Password }
            FormSwitch { caption: page.tr('encrypt'); current: page.encrypt; onToggled: page.encrypt = nextValue }
            TextField { id: phrase; width: parent.width; placeholderText: page.tr('passphrase'); echoMode: TextInput.Password }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.tr('keep'); fontSize: 'small' }
            FormSwitch { caption: page.tr('forget'); current: page.forget; onToggled: page.forget = nextValue }
            FormSwitch { caption: page.tr('autoSync'); current: page.autoSync; onToggled: page.autoSync = nextValue }
            FormSwitch { caption: page.tr('insecure'); current: page.insecure; onToggled: page.insecure = nextValue }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.tr('risk'); visible: page.insecure; color: theme.palette.normal.negative }
            FormRow { caption: page.tr('test'); onClicked: page.submit('test') }
            FormRow { caption: page.tr('run'); onClicked: page.submit('run') }
        }
    }
}
