var labels = {
    myday:['我的一天','My Day'], tomorrow:['明天','Tomorrow'], important:['重要','Important'],
    planned:['计划内','Planned'], all:['全部','All'], completed:['已完成','Completed'],
    overdue:['已过期','Overdue'], today:['今天','Today'], later:['以后','Later'],
    tasks:['任务','Tasks'], lists:['清单','Lists'], newList:['新建清单','New list'],
    newGroup:['新建分组','New group'], group:['分组','Group'], none:['无','None'],
    name:['名称','Name'], edit:['编辑','Edit'], remove:['删除','Delete'], move:['移动到','Move to'],
    save:['保存','Save'], cancel:['取消','Cancel'], search:['搜索','Search'],
    settings:['设置','Settings'], sync:['同步','Sync'], syncing:['正在同步…','Syncing…'],
    local:['仅本机','On this device'], synced:['已同步','Synced'], failed:['同步失败','Sync failed'],
    ready:['可同步','Ready to sync'], sort:['排序','Sort by'], manual:['自定义','Manual'],
    due:['截止日期','Due date'], added:['添加时间','Date added'], alpha:['名称','Alphabetical'],
    importance:['重要程度','Importance'], dated:['有日期','Dated'], empty:['暂无任务','No tasks here'],
    add:['添加任务','Add task'], hint:['添加任务 · 明天 !重要 #标签','Add task · tomorrow !important #tag'],
    rollover:['顺延至今天','Bring forward'], skip:['跳过','Skip'], star:['切换重要标记','Toggle importance'],
    unpin:['移出我的一天','Remove from My Day'], done:['切换完成状态','Toggle completion'],
    deleteList:['删除清单？任务将移到默认清单。','Delete list? Tasks will move to the default list.'],
    deleteGroup:['删除分组？清单将保留。','Delete group? Its lists will be kept.'],
    deleteTask:['删除这项任务？','Delete this task?'], accent:['标识色','Accent'], emoji:['表情','Emoji'],
    alarm:['无法设置系统提醒','Could not set system reminder'],
    recovery:['数据损坏，已备份原文件。','Damaged data: the original file was backed up.'],
    BRIDGE:['无法连接本地服务','Local service unavailable'], CONFIG_MISSING:['请先设置 WebDAV','Set up WebDAV first'],
    REQUEST_FAILED:['操作失败','Request failed'], NOT_FOUND:['此项目已不存在','Item no longer exists']
}
function language(pref, locale) {
    if (pref === 'en' || pref === 'zh-CN') return pref
    return /^zh(?:$|[-_.])/i.test(locale) ? 'zh-CN' : 'en'
}
function tr(lang, key) {
    return Object.prototype.hasOwnProperty.call(labels, key) ? labels[key][lang === 'zh-CN' ? 0 : 1] : key
}
function listName(lang, list) {
    if (!list) return ''
    if (list.id === 'list_default' && (!list.name || list.name === '任务' || list.name === 'Tasks')) return tr(lang, 'tasks')
    return list.name
}
