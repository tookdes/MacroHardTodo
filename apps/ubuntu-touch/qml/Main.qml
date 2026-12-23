import QtQuick 2.4
import QtMultimedia 5.6
import Ubuntu.Components 1.3
import "js/api.js" as Api
import "js/Translation.js" as Translation

MainView {
    id: root
    applicationName: "com.macrohardtodo.ut"
    automaticOrientation: true
    anchorToKeyboard: true
    width: units.gu(45)
    height: units.gu(75)
    property var dbState: ({seq:0, settings:{}, profile:{}, sync:{}, lists:[], groups:[], sidebar:[], smartCounts:{}})
    readonly property string language: Translation.language(dbState.settings.language, Qt.locale().name)
    // UITK 1.3 exposes the current Theme.name via the inherited theme object.
    theme.name: dbState.settings.theme === 'dark' ? 'Ubuntu.Components.Themes.SuruDark' : 'Ubuntu.Components.Themes.Ambiance'
    property var transport
    property var nextState: Api.latest()
    property bool polling: false
    property bool syncing: false
    property bool opening: false
    property var pages: []
    readonly property bool smoke: Qt.application.arguments.indexOf('--smoke-test') >= 0
    readonly property bool dump: Qt.application.arguments.indexOf('--dump-tree') >= 0
    property bool reported: false

    function tr(key) { return Translation.tr(language, key) }
    function notify(message) { toast.text = message; dismiss.restart() }
    function playDone(isStep) {
        if (dbState.settings.playCompletionSound !== false) (isStep ? stepSound : doneSound).play()
    }
    function request(method, path, body, success, failure) {
        function error(code) {
            notify(tr(code) === code ? tr('REQUEST_FAILED') + ' · ' + code : tr(code))
            if (failure) failure(code)
        }
        if (!transport) return error('BRIDGE')
        transport(method, path, body, function (data) {
            if (method !== 'GET' && path !== '/debug/ui-tree') refresh()
            if (success) success(data)
        }, error)
    }
    function refresh() {
        if (!transport) return
        var current = nextState()
        polling = true
        request('GET', '/state', null, function (state) {
            if (!current()) return
            polling = false
            if (state.seq <= dbState.seq) return
            if (state.warning && !dbState.warning) notify(tr('recovery'))
            dbState = state
            if (smoke && state.sync.message !== 'SYNCED') return
            if (!opened && (smoke || dump || layout.columns > 1)) {
                opened = true
                showTasks(smoke || dump ? 'all' : 'myday', '')
            }
        }, function () { if (current()) polling = false })
    }
    property bool opened: false
    function sync() {
        if (syncing || dbState.sync.running) return
        if (!dbState.settings.webdavUrl && !smoke) {
            refresh()
            notify(tr('CONFIG_MISSING'))
            return
        }
        syncing = true
        request('POST', '/sync/run', {}, function () { syncing = false }, function () { syncing = false; refresh() })
    }
    function showTasks(view, listId) {
        if (smoke && !reported) homeFrame.start()
        else openPage('TasksPage.qml', {view:view, listId:listId})
    }
    // Let the populated Home list lay out before replacing it on a single column.
    Timer {
        id: homeFrame
        interval: 120; repeat: true
        onTriggered: if (home.ready && home.width > 0 && home.height > 0) {
            stop()
            root.openPage('TasksPage.qml', {view:'all', listId:''})
        }
    }
    function openPage(file, props) {
        if (opening) return
        var fromHome = file === 'TasksPage.qml' || file === 'SettingsPage.qml'
        var stack = fromHome ? [] : pages.slice()
        var source = stack.length ? stack[stack.length-1] : home
        props = props || {}
        props.app = root
        opening = true
        var incubator = layout.addPageToNextColumn(source, Qt.resolvedUrl(file).toString(), props)
        function loaded(status) {
            if (status === Component.Loading) return
            opening = false
            if (status !== Component.Ready) { notify(tr('REQUEST_FAILED')); return }
            var page = incubator.object
            pages = stack.concat([page])
            // Also follow UITK's native back action (including the hardware key).
            page.Component.destruction.connect(function () {
                var i = pages.indexOf(page)
                if (i >= 0) pages = pages.slice(0, i)
            })
        }
        if (incubator && (incubator.status === Component.Null || incubator.status === Component.Loading))
            incubator.onStatusChanged = loaded
        else loaded(incubator ? incubator.status : Component.Error)
    }
    function back(source) {
        if (!opening && pages.length && pages[pages.length-1] === source) layout.removePages(source)
    }
    function report(page, count) {
        if (reported || !(smoke || dump) || !home.ready || page.width <= 0 || page.height <= 0) return
        reported = true
        request('POST', '/debug/ui-tree', {width:Math.round(width), height:Math.round(height),
            lists:dbState.lists.length, groups:dbState.groups.length, tasks:count, columns:layout.columns,
            seq:dbState.seq, ok:true, synced:dbState.sync.message === 'SYNCED'}, function (ack) {
                if (smoke && ack.ok) Qt.quit()
            })
    }
    // Also compile the lazy pages and popups without creating real system alarms.
    function checkComponents() {
        var files = ['SettingsPage', 'WebDavPage', 'DetailPage', 'ReminderManager',
                     'components/ProfileDialog', 'components/StructureDialog', 'components/ContentHubPicker',
                     'components/DatePickerDialog', 'components/RepeatDialog', 'components/ReminderDialog']
        for (var i = 0; i < files.length; ++i) {
            var component = Qt.createComponent(Qt.resolvedUrl(files[i] + '.qml'))
            if (component.status !== Component.Ready) {
                console.error(component.errorString())
                return false
            }
        }
        return true
    }
    Component.onCompleted: Api.connect(Qt.application.arguments, function (send) {
        transport = send
        if (smoke && !checkComponents()) { Qt.quit(); return }
        if (smoke) sync()
        else refresh()
    }, function () { notify(tr('BRIDGE')) })
    Timer {
        interval: 3000; repeat: true
        running: !!root.transport && !root.smoke && Qt.application.state === Qt.ApplicationActive
        onTriggered: if (!root.polling) root.refresh()
    }
    SoundEffect { id: doneSound; source: "../assets/sounds/complete.wav" }
    SoundEffect { id: stepSound; source: "../assets/sounds/step-complete.wav" }
    Loader {
        active: !root.smoke && !root.dump && root.dbState.seq > 0
        sourceComponent: Component { ReminderManager { app: root } }
    }
    AdaptivePageLayout {
        id: layout
        anchors.fill: parent
        primaryPage: HomePage { id: home; app: root }
        onColumnsChanged: if (columns > 1 && root.dbState.seq && !root.pages.length && !root.smoke) root.showTasks('myday', '')
    }
    Rectangle {
        visible: dismiss.running
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: units.gu(8)
        width: Math.min(parent.width - units.gu(4), toast.implicitWidth + units.gu(4))
        height: toast.height + units.gu(2)
        radius: units.gu(1)
        color: theme.palette.normal.overlay
        border.color: theme.palette.normal.overlaySecondaryText
        Label {
            id: toast
            anchors.centerIn: parent
            width: parent.width - units.gu(4)
            color: theme.palette.normal.overlayText
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }
        Timer { id: dismiss; interval: 3500 }
    }
}
