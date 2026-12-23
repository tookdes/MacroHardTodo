// Qt 5.6 JavaScript. Only send fields owned by the editor, never a task snapshot.
var words = {
    back: ['返回', 'Back'], save: ['保存', 'Save'], cancel: ['取消', 'Cancel'], clear: ['清除', 'Clear'],
    remove: ['删除', 'Delete'], confirm: ['确认删除？', 'Delete this item?'], none: ['无', 'None'],
    settings: ['设置', 'Settings'], profile: ['个人资料', 'Profile'], name: ['昵称', 'Display name'],
    subtitle: ['副标题', 'Subtitle'], avatar: ['选择头像', 'Choose avatar'], reset: ['恢复默认头像', 'Reset avatar'],
    sync: ['WebDAV 多端同步', 'WebDAV sync'], server: ['服务器地址', 'Server URL'], user: ['账号', 'Username'],
    password: ['密码', 'Password'], passphrase: ['加密口令', 'Passphrase'], encrypt: ['MHT1 端到端加密', 'MHT1 end-to-end encryption'],
    keep: ['留空保留原凭据；更换地址或账号须重新输入。', 'Leave secrets blank to keep them. Re-enter them if the server or username changes.'],
    forget: ['清除已存凭据', 'Forget stored secrets'], insecure: ['允许 HTTP / 自签证书', 'Allow HTTP / self-signed TLS'],
    risk: ['仅限可信内网。凭据可能被截获。', 'Trusted networks only. Credentials may be intercepted.'],
    autoSync: ['更改后自动同步', 'Sync after changes'], test: ['保存并测试连接', 'Save and test connection'],
    run: ['保存并立即同步', 'Save and sync now'], saved: ['已保存', 'Saved'], tested: ['连接成功', 'Connected'], synced: ['同步完成', 'Sync complete'],
    language: ['语言', 'Language'], system: ['跟随系统', 'System'], 'zh-CN': ['简体中文', '简体中文'], en: ['English', 'English'],
    theme: ['外观', 'Appearance'], dark: ['深色', 'Dark'], light: ['浅色', 'Light'], weekStartsOn: ['每周起始日', 'Week starts on'],
    myDayRollover: ['跨日顺延', 'Carry unfinished tasks over'], off: ['关闭', 'Off'], prompt: ['询问', 'Ask'], auto: ['自动', 'Automatic'],
    playCompletionSound: ['完成音效', 'Completion sound'], confirmBeforeDelete: ['删除前确认', 'Confirm before deleting'],
    reminderEnabled: ['启用提醒', 'Enable reminders'], addTasksOnTop: ['新任务置顶', 'Add tasks at top'], moveStarredToTop: ['重要任务置顶', 'Starred tasks first'],
    showListAccentDots: ['清单颜色圆点', 'List accent dots'], showDueTodayInMyDay: ['显示今天到期的任务', 'Include tasks due today'],
    showOverdueInMyDay: ['显示已逾期的任务', 'Include overdue tasks'], autoHideEmptySmartLists: ['隐藏空智能列表', 'Hide empty smart lists'],
    smart: ['智能列表', 'Smart lists'], myday: ['我的一天', 'My Day'], tomorrow: ['明天', 'Tomorrow'], important: ['重要', 'Important'],
    planned: ['计划内', 'Planned'], all: ['全部', 'All'], completed: ['已完成', 'Completed'], tasks: ['任务', 'Tasks'],
    detail: ['任务详情', 'Task details'], event: ['日程详情', 'Event details'], title: ['标题', 'Title'], move: ['清单', 'List'],
    step: ['添加步骤', 'Add a step'], rename: ['编辑步骤', 'Edit step'], notes: ['添加备注', 'Add notes'], tag: ['添加标签', 'Add tag'],
    attach: ['添加附件', 'Add attachment'], path: ['本地文件路径', 'Local file path'], openFailed: ['无法打开文件', 'Cannot open file'],
    due: ['截止日期', 'Due date'], time: ['截止时间', 'Due time'], start: ['开始', 'Start'], today: ['今天', 'Today'],
    reminder: ['添加提醒', 'Add reminder'], absolute: ['指定时间', 'Date and time'], offset: ['相差分钟数', 'Minute offset'], dayOffset: ['相差天数', 'Day offset'],
    relative: ['负数表示提前，正数表示延后。', 'Use negative numbers for earlier reminders, positive for later.'],
    unknown: ['包含不支持的提醒，请在其他设备编辑。', 'Edit unsupported reminders on another device.'],
    repeatRule: ['重复', 'Repeat'], daily: ['每天', 'Daily'], weekly: ['每周', 'Weekly'], monthly: ['每月', 'Monthly'], yearly: ['每年', 'Yearly'],
    cn_workday: ['中国法定工作日', 'Chinese working days'], basis: ['重复依据', 'Repeat from'], schedule: ['计划日期', 'Scheduled date'], completion: ['完成日期', 'Completion date'],
    interval: ['间隔', 'Interval'], endDate: ['结束日期', 'End date'], total: ['总次数（可选）', 'Total occurrences (optional)'],
    anchorDay: ['每月第几天', 'Day of month'], anchorMonth: ['月份', 'Month'],
    missing: ['未找到任务', 'Task not found'], retry: ['重试', 'Retry'], invalid: ['请检查输入', 'Check your input']
}
function t(lang, key) { return words[key] ? words[key][lang === 'zh-CN' ? 0 : 1] : key }
function weekdays(lang) {
    return lang === 'zh-CN' ? ['周日','周一','周二','周三','周四','周五','周六'] : ['Sun','Mon','Tue','Wed','Thu','Fri','Sat']
}
function labels(lang, keys) { return keys.map(function(k) { return t(lang, k) }) }
function listName(lang, list) {
    return list.id === 'list_default' && ['', 'Tasks', '任务'].indexOf(list.name || '') >= 0 ? t(lang, 'tasks') : list.name
}
function pad(n) { return (n < 10 ? '0' : '') + n }
function dateKey(d) { return d.getFullYear() + '-' + pad(d.getMonth()+1) + '-' + pad(d.getDate()) }
function clock(d) { return pad(d.getHours()) + ':' + pad(d.getMinutes()) }
function localDate(day, time) {
    var parts = (day || dateKey(new Date())).split('-'), hm = (time || '09:00').split(':')
    return new Date(+parts[0], +parts[1]-1, +parts[2], +hm[0], +hm[1])
}
function tagsWith(tags, text) {
    var result = (tags || []).slice()
    var tag = text.trim().replace(/^#+/, '').trim()
    if (tag && !result.some(function(x) { return x.toLowerCase() === tag.toLowerCase() })) result.push(tag)
    return result
}
function without(items, i) { var result = items.slice(); result.splice(i, 1); return result }
function repeatPatch(freq, basis, interval, days, day, month, end, total) {
    // PATCH is incremental: null removes stale constraints when switching frequency.
    // Do not reset the server's occurrenceIndex or copy unknown rule fields.
    return {freq:freq, basis:basis, interval:Number(interval), endDate:end || null,
            totalOccurrences:total ? Number(total) : null,
            byWeekday:freq === 'weekly' && days.length ? days : null,
            anchorDay:freq === 'monthly' || freq === 'yearly' ? Number(day) : null,
            anchorMonth:freq === 'yearly' ? Number(month)-1 : null}
}
function reminders(task) {
    if (task.reminders && task.reminders.length) return task.reminders
    return typeof task.reminderAt === 'number' ? [{kind:'absolute', at:task.reminderAt}] : []
}
function reminderPatch(items) {
    var result = []
    for (var i=0; i<items.length; ++i) {
        var r = items[i]
        if (r.kind === 'absolute') result.push({kind:r.kind, at:r.at})
        else if (r.kind === 'offset') result.push({kind:r.kind, minutes:r.minutes})
        else if (r.kind === 'dayOffset') result.push({kind:r.kind, days:r.days, time:r.time})
        else return null
    }
    return {reminders:result}
}
function describe(lang, r) {
    if (r.kind === 'absolute') return dateKey(new Date(r.at)) + ' ' + clock(new Date(r.at))
    if (r.kind === 'offset') return t(lang,r.kind) + ': ' + r.minutes
    if (r.kind === 'dayOffset') return t(lang,r.kind) + ': ' + r.days + ' · ' + r.time
    return t(lang,'unknown')
}
function textPatch(draft) {
    var sent = {}
    if (draft.title !== undefined) sent.title = draft.title
    if (draft.notes !== undefined) sent.notes = draft.notes
    return sent
}
// A late response can acknowledge only values that are still current.
function acknowledge(draft, sent) {
    Object.keys(sent).forEach(function(key) {
        if (draft[key] === sent[key]) delete draft[key]
    })
}
// The last edit may arrive while the header or adaptive layout is removing
// the page. Keep its write ordered behind an outstanding request, without
// retaining a callback into the destroyed page.
function textWriter(app, path, draft) {
    var active = false, detached = false
    function flush(done, failed) {
        if (active || !Object.keys(draft).length) return
        var sent = textPatch(draft)
        active = true
        app.request('PATCH', path, sent, function(result) {
            active = false
            acknowledge(draft, sent)
            if (detached) flush()
            else done(result)
        }, function() {
            active = false
            if (!detached) failed()
            else if (JSON.stringify(sent) !== JSON.stringify(textPatch(draft))) flush()
        })
    }
    function detach(deleting) {
        detached = true
        if (deleting) { draft = {}; return }
        if (draft.title !== undefined && !draft.title.trim()) delete draft.title
        flush()
    }
    return {flush:flush, detach:detach}
}
function config(url, user, password, phrase, encrypt, auto, insecure, forget) {
    var body = {webdavUrl:url.trim(), webdavUser:user.trim(), webdavEncrypt:encrypt,
                webdavAutoSyncOnChange:auto, webdavAllowInsecure:insecure}
    if (password || forget) body.webdavPassword = password || null
    if (phrase || forget) body.webdavPassphrase = phrase || null
    return body
}
