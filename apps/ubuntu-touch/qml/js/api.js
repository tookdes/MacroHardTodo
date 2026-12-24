// Qt 5.6: keep this module ES5 and independent of the page that started a request.
function bridgeFile(args) {
    for (var i = 0; i < args.length; ++i)
        if (/^--bridge=file:\/\/\//.test(args[i])) return args[i].slice(9)
    return ''
}

function connect(args, ready, fail) {
    var file = bridgeFile(args)
    if (!file) return fail('BRIDGE')
    send(null, 'GET', file, null, function (config) {
        if (!config || !/^http:\/\/127\.0\.0\.1:[1-9]\d{0,4}$/.test(config.baseUrl) ||
                typeof config.token !== 'string' || !/^[A-Za-z0-9_-]+$/.test(config.token)) return fail('BRIDGE')
        ready(function (method, path, body, done, error) {
            send(config, method, path, body, done, error)
        })
    }, fail)
}

function send(config, method, path, body, done, fail) {
    var xhr = new XMLHttpRequest(), finished = false
    var url = config ? config.baseUrl + path : path
    function finish(ok, value) {
        if (finished) return
        finished = true
        if (ok) done(value)
        else fail(value)
    }
    try {
        try { xhr.open(method, url, true) }
        catch (e) {
            // Xenial's QML engine rejects PATCH in open(), before sending anything.
            if (method !== 'PATCH') throw e
            xhr.open('POST', url, true)
            xhr.setRequestHeader('X-HTTP-Method-Override', 'PATCH')
        }
        if (config) xhr.setRequestHeader('Authorization', 'Bearer ' + config.token)
        if (body != null) xhr.setRequestHeader('Content-Type', 'application/json')
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== 4 || finished) return
            var data
            try { data = JSON.parse(xhr.responseText) }
            catch (e) { return finish(false, xhr.status ? 'INVALID_JSON' : 'BRIDGE') }
            if ((!config && xhr.status === 0) || (xhr.status >= 200 && xhr.status < 300)) finish(true, data)
            else finish(false, data && data.error || 'REQUEST_FAILED')
        }
        if (body == null) xhr.send()
        else xhr.send(JSON.stringify(body))
    } catch (e) {
        if (finished) throw e
        finish(false, 'BRIDGE')
    }
}

// A request may finish after UITK has pruned its page. Keep Main's state refresh
// and error reporting, but never call a handler in a destroyed QML context.
function pageClient(app) {
    var active = true
    return {
        close:function () { active = false },
        request:function (method, path, body, done, failed) {
            app.request(method, path, body, function (value) {
                if (active && done) done(value)
            }, function (code) {
                if (active && failed) failed(code)
            })
        }
    }
}

// Independent generations for /state, task searches and reminder projections.
function latest() {
    var serial = 0
    return function () {
        var ticket = ++serial
        return function () { return ticket === serial }
    }
}

function tasksPath(view, list, query, includeCompleted) {
    return '/tasks?' + (list ? 'list=' + encodeURIComponent(list) : 'view=' + encodeURIComponent(view)) +
        '&q=' + encodeURIComponent(query.trim()) + (includeCompleted ? '&includeCompleted=1' : '')
}

function defaultCollapsedSections(viewKey, hasQuery) {
    if (hasQuery) return []
    return viewKey.indexOf('list:') === 0 ||
        viewKey === 'smart:myday' ||
        viewKey === 'smart:tomorrow' ||
        viewKey === 'smart:important'
        ? ['completed']
        : []
}

function collapsedSections(settings, viewKey, hasQuery) {
    var all = settings && settings.collapsedSections
    if (all && Array.isArray(all[viewKey])) return all[viewKey]
    return defaultCollapsedSections(viewKey, hasQuery)
}

function filterRows(tasks, section, planned, collapsed, completedView) {
    var groups = ['overdue', 'today', 'tomorrow', 'later'], result = []
    var folded = collapsed || []
    var filtered = tasks.filter(function (t) {
        return !section || (section === 1 ? t.importance === 'high' : !!t.dueDate)
    })
    if (completedView) return filtered
    var active = filtered.filter(function (t) { return !t.completed })
    var done = filtered.filter(function (t) { return !!t.completed })
    if (planned) {
        groups.forEach(function (key) {
            var rows = active.filter(function (t) { return t.plannedGroup === key })
            if (!rows.length) return
            var closed = folded.indexOf(key) !== -1
            result.push({heading:key, count:rows.length, folded:closed})
            if (!closed) result = result.concat(rows)
        })
    } else {
        result = active
    }
    if (done.length) {
        var doneClosed = folded.indexOf('completed') !== -1
        result.push({heading:'completed', count:done.length, folded:doneClosed})
        if (!doneClosed) result = result.concat(done)
    }
    return result
}

function smartEnabled(visibility, id) {
    return id === 'tomorrow' ? (visibility || {})[id] === true : (visibility || {})[id] !== false
}

function sidebar(state) {
    var lists = {}, groups = {}, rows = [], settings = state.settings
    state.lists.forEach(function (l) { lists[':' + l.id] = l })
    state.groups.forEach(function (g) { groups[':' + g.id] = g })
    // As in core: My Day is pinned; Tomorrow is opt-in; the rest are opt-out.
    var visibility = settings.smartListVisibility || {}
    rows.push({smart:'myday', count:state.smartCounts.myday || 0})
    ;['tomorrow', 'important', 'planned', 'all', 'completed'].forEach(function (id) {
        var count = state.smartCounts[id] || 0
        if (smartEnabled(visibility, id) && (!settings.autoHideEmptySmartLists || count))
            rows.push({smart:id, count:count})
    })
    function list(id, nested) {
        var item = lists[':' + id]
        if (item) rows.push({item:item, nested:nested, count:item.count})
    }
    list('list_default', false)
    state.sidebar.forEach(function (entry) {
        if (entry.kind === 'list') return list(entry.id, false)
        var group = groups[':' + entry.id]
        if (!group) return
        var folded = (settings.collapsedGroups || []).indexOf(entry.id) !== -1
        rows.push({item:group, group:true, folded:folded, count:entry.listIds.length})
        if (!folded) entry.listIds.forEach(function (id) { list(id, true) })
    })
    return rows
}

function reminderTime(task, rule) {
    if (!rule) return NaN
    if (rule.kind === 'absolute') return rule.at
    var day = task.startDate || task.dueDate
    if (!day || (rule.kind !== 'dayOffset' && rule.kind !== 'offset')) return NaN
    var relative = rule.kind === 'offset'
    var anchor = task.startDate ? task.startTime : task.dueTime
    var time = relative ? (task.isAllDay || !anchor ? '09:00' : anchor) : rule.time
    if (!time) return NaN
    var date = day.split('-'), clock = time.split(':')
    var local = new Date(+date[0], +date[1]-1, +date[2] + (relative ? 0 : rule.days), +clock[0], +clock[1])
    return local.getTime() + (relative ? rule.minutes * 60000 : 0)
}

var alarmPrefix = 'MacroHard Todo · '
function reminders(tasks, now) {
    var wanted = {}
    tasks.forEach(function (task) {
        if (task.completed || task.deletedAt) return
        var rules = task.reminders && task.reminders.length ? task.reminders : [{kind:'absolute', at:task.reminderAt}]
        rules.forEach(function (rule) {
            // UITK AlarmUtils::normalizeDate discards milliseconds on save.
            var at = Math.floor(reminderTime(task, rule) / 1000) * 1000
            if (!(at > now) || !isFinite(at)) return
            var message = alarmPrefix + task.title
            wanted[at + ':' + message] = {at:at, message:message}
        })
    })
    return wanted
}
