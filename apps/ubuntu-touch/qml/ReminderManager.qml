import QtQuick 2.4
import Ubuntu.Components 1.3
import "js/api.js" as Api

Item {
    id: manager
    property var app
    property int revision: app.dbState.seq
    property var nextRead: Api.latest()
    property var pending: ({})
    AlarmModel {
        id: alarms
        // The first model refresh and persistent saves/cancels are asynchronous.
        // Recheck if an obsolete save lands after a task was removed or disabled.
        onCountChanged: debounce.restart()
    }
    Component {
        id: factory
        Alarm {
            type: Alarm.OneTime
            property string key
            onStatusChanged: {
                if (status === Alarm.InProgress || !key) return
                if (error !== Alarm.NoError || status === Alarm.Fail) manager.app.notify(manager.app.tr('alarm'))
                delete manager.pending[key]
                destroy()
            }
        }
    }
    // AlarmModel is persistent and shared. Only reconcile our own one-shot alarms,
    // including when a task is completed/deleted remotely or reminders are disabled.
    function reconcile(tasks) {
        var wanted = Api.reminders(tasks, Date.now())
        for (var i = alarms.count - 1; i >= 0; --i) {
            var alarm = alarms.get(i)
            if (!alarm || alarm.type !== Alarm.OneTime || alarm.message.indexOf(Api.alarmPrefix) !== 0) continue
            var key = alarm.date.getTime() + ':' + alarm.message
            if (wanted[key]) delete wanted[key]
            else if (alarm.status === Alarm.Ready) alarm.cancel()
        }
        Object.keys(wanted).forEach(function (key) {
            if (pending[key]) return
            var item = wanted[key]
            var alarm = factory.createObject(manager, {date:new Date(item.at), message:item.message, key:key})
            pending[key] = alarm
            alarm.save()
        })
    }
    function reload() {
        var current = nextRead()
        if (app.dbState.settings.reminderEnabled === false) return reconcile([])
        app.request('GET', '/reminders', null, function (tasks) { if (current()) reconcile(tasks) })
    }
    onRevisionChanged: { nextRead(); debounce.restart() }
    Timer { id: debounce; interval: 600; running: true; onTriggered: manager.reload() }
}
