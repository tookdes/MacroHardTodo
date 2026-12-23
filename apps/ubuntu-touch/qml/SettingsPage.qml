import QtQuick 2.4
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "components"
import "js/Forms.js" as Forms
import "js/api.js" as Api

Page {
    id: page
    property var app
    property var client: Api.pageClient(app)
    Component.onDestruction: client.close()
    property var prefs: app && app.dbState ? app.dbState.settings || {} : ({})
    property var smart: ['myday','tomorrow','important','planned','all','completed']
    function tr(key) { return Forms.t(app && app.language, key) }
    function update(key, value) {
        var change = {}
        change[key] = value
        app.request('PATCH', '/settings', change, function() {})
    }
    header: PageHeader {
        title: page.tr('settings')
        leadingActionBar.actions: Action { iconName: 'back'; text: page.tr('back'); onTriggered: page.app.back(page) }
    }
    Flickable {
        anchors { fill: parent; topMargin: page.header.height }
        contentHeight: form.height + units.gu(2)
        clip: true
        Column {
            id: form
            width: parent.width
            FormRow {
                caption: page.tr('profile')
                value: page.app && page.app.dbState && page.app.dbState.profile ? page.app.dbState.profile.name : ''
                onClicked: PopupUtils.open(Qt.resolvedUrl('components/ProfileDialog.qml'), this, {app:page.app})
            }
            FormRow { caption: page.tr('sync'); value: '›'; onClicked: page.app.openPage('WebDavPage.qml', {}) }
            Repeater {
                model: ['language','theme','myDayRollover','weekStartsOn']
                OptionSelector {
                    id: selector
                    width: form.width - units.gu(4)
                    x: units.gu(2)
                    property var keys: [['system','zh-CN','en'], ['system','light','dark'], ['off','prompt','auto'], ['system',0,1,2,3,4,5,6]][index]
                    property string locale: page.app ? page.app.language : 'en'
                    property int saved: Math.max(0, keys.indexOf(page.prefs[modelData]))
                    property bool ready: false
                    text: page.tr(modelData)
                    function populate() {
                        // Model replacement resets the index. Never PATCH this transient selection.
                        ready = false
                        model = index === 3 ? [page.tr('system')].concat(Forms.weekdays(locale)) : Forms.labels(locale, keys)
                        selectedIndex = saved
                        ready = true
                    }
                    Component.onCompleted: populate()
                    onLocaleChanged: if (ready) populate()
                    onSavedChanged: if (ready) selectedIndex = saved
                    onSelectedIndexChanged: if (ready && selectedIndex >= 0 && selectedIndex !== saved) {
                        var patch = {}
                        patch[modelData] = keys[selectedIndex]
                        page.client.request('PATCH', '/settings', patch, function() {}, function() { selector.selectedIndex = selector.saved })
                    }
                }
            }
            Repeater {
                model: ['playCompletionSound','confirmBeforeDelete','reminderEnabled','addTasksOnTop','moveStarredToTop','showListAccentDots','showDueTodayInMyDay','showOverdueInMyDay','autoHideEmptySmartLists']
                FormSwitch {
                    caption: page.tr(modelData)
                    current: page.prefs[modelData] === undefined ? index < 7 : !!page.prefs[modelData]
                    onToggled: page.update(modelData, nextValue)
                }
            }
            Label { x: units.gu(2); height: units.gu(5); verticalAlignment: Text.AlignVCenter; text: page.tr('smart'); font.bold: true }
            Repeater {
                model: page.smart
                FormSwitch {
                    caption: page.tr(modelData)
                    current: (page.prefs.smartListVisibility || {})[modelData] !== false
                    onToggled: {
                        var patch = {}
                        patch[modelData] = nextValue
                        page.update('smartListVisibility', patch)
                    }
                }
            }
        }
    }
}
