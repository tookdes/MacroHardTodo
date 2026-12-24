const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

const read = name => fs.readFileSync(path.join(__dirname, '../qml', name), 'utf8')
function load(name, globals = {}) {
  const context = vm.createContext(globals)
  vm.runInContext(read('js/' + name + '.js'), context, {filename:name + '.js'})
  return context
}
const plain = value => JSON.parse(JSON.stringify(value))
const args = ['qmlscene', '--bridge=file:///private/bridge%20file.json', '--smoke-test']
function harness() {
  const queue = [], errors = [], values = []
  class Xhr {
    headers = {}
    open(method, url, async) {
      assert.equal(async, true)
      if (method === 'PATCH') throw new Error('Unsupported HTTP method type')
      Object.assign(this, {method, url})
    }
    setRequestHeader(k, v) { this.headers[k] = v }
    send(body) { this.body = body; queue.push(this) }
    reply(status, data) {
      Object.assign(this, {readyState:4, status, responseText:typeof data === 'string' ? data : JSON.stringify(data)})
      this.onreadystatechange()
    }
  }
  const api = load('api', {XMLHttpRequest:Xhr})
  const fail = e => errors.push(e)
  let request
  api.connect(args, send => { request = send }, fail)
  const file = queue.shift()
  function connect(baseUrl = 'http://127.0.0.1:3456') { file.reply(0, {baseUrl, token:'opaque_1-2'}) }
  function call(method, route, body) { request(method, route, body, v => values.push(plain(v)), fail); return queue.shift() }
  return {api, file, connect, call, errors, values, queue, get send() { return request }}
}

test('private file bootstrap, origin pinning and Qt 5.6 PATCH fallback', () => {
  const h = harness()
  assert.equal(h.api.bridgeFile(['--bridge=https://external']), '')
  assert.equal(h.file.url, 'file:///private/bridge%20file.json')
  assert.deepEqual(h.file.headers, {})
  h.connect()
  const patch = h.call('PATCH', '/tasks/a', {importance:'high'})
  assert.equal(patch.url, 'http://127.0.0.1:3456/tasks/a')
  assert.equal(patch.method, 'POST')
  assert.equal(patch.headers.Authorization, 'Bearer opaque_1-2')
  assert.equal(patch.headers['X-HTTP-Method-Override'], 'PATCH')
  assert.equal(patch.headers['Content-Type'], 'application/json')
  assert.deepEqual(JSON.parse(patch.body), {importance:'high'})
  for (const url of ['http://127.0.0.1:1234@external','http://127.0.0.1.example:1234','https://example']) {
    const bad = harness(); bad.connect(url)
    assert.deepEqual(bad.errors, ['BRIDGE']); assert.equal(bad.send, undefined)
  }
})

test('one callback per request; malformed, offline and API errors do not poison subsequent reads', () => {
  const h = harness(); h.connect()
  const first = h.call('GET','/state')
  assert.equal(first.body, undefined)
  first.reply(401, {error:'UNAUTHORIZED'}); first.reply(200, {seq:999})
  h.call('GET','/state').reply(200, 'not json')
  h.call('GET','/state').reply(0, '')
  h.call('GET','/state').reply(200, {seq:4})
  assert.deepEqual(h.errors, ['UNAUTHORIZED','INVALID_JSON','BRIDGE'])
  assert.deepEqual(h.values, [{seq:4}])
})

function handlers(source, globals, names) {
  vm.createContext(globals)
  for (const fn of names) {
    const start = source.indexOf('    function ' + fn + '(')
    assert.ok(start > 0, fn)
    vm.runInContext(source.slice(start, source.indexOf('\n    }',start)+6), globals)
  }
  return globals
}

// Run Main's actual request/state/smoke handlers with only the visual surface stubbed.
function main(h) {
  const source = read('Main.qml')
  const translations = load('Translation')
  const globals = {transport:h.send, polling:false, syncing:false, smoke:true, dump:false, opened:false,
    nextState:h.api.latest(), dbState:{seq:0, settings:{}, sync:{}}, reported:false, width:321, height:640,
    home:{ready:true}, layout:{columns:1}, Qt:{quit(){ globals.quit = true }},
    tr:k => translations.tr('en', k), notify:message => { globals.notice = message }, showTasks:view => { globals.view = view }}
  return handlers(source, globals, ['request','refresh','sync','report'])
}

test('sync smoke waits for state, rendered task count and server acknowledgement', () => {
  const h = harness(); h.connect(); const app = main(h)
  app.sync()
  const sync = h.queue.shift(); assert.match(sync.url, /\/sync\/run$/); sync.reply(200, {ok:true})
  h.queue.shift().reply(200, {seq:7, sync:{message:'SYNCED'}, lists:[{}], groups:[]})
  assert.equal(app.view, 'all')
  app.report({width:300,height:600},3)
  const report = h.queue.shift()
  assert.equal(report.method, 'POST'); assert.match(report.url,/\/debug\/ui-tree$/)
  assert.deepEqual(JSON.parse(report.body), {width:321,height:640,lists:1,groups:0,tasks:3,columns:1,seq:7,ok:true,synced:true})
  assert.equal(app.quit, undefined)
  report.reply(200, {ok:true})
  assert.equal(app.quit, true); assert.equal(h.queue.length, 0)
})

test('write refresh supersedes in-flight poll; old requests and lower revisions never replace current state', () => {
  const h = harness(); h.connect(); const app = main(h)
  app.refresh()
  const slow = h.queue.shift()
  app.request('PATCH','/settings',{language:'en'})
  h.queue.shift().reply(200, {})
  h.queue.shift().reply(200, {seq:9,sync:{}})
  slow.reply(200, {seq:8,sync:{}})
  app.refresh(); h.queue.shift().reply(200, {seq:6,sync:{}})
  assert.equal(app.dbState.seq, 9)
  app.refresh(); h.queue.shift().reply(500, {error:'REQUEST_FAILED'})
  assert.equal(app.polling,false); assert.equal(app.notice,'Request failed')
  const searches = h.api.latest(), old = searches(), current = searches()
  assert.equal(old(), false); assert.equal(current(), true)
  assert.equal(h.api.tasksPath('', 'a&b', ' #x + '), '/tasks?list=a%26b&q=%23x%20%2B')
  assert.equal(h.api.tasksPath('', 'a&b', ' #x + ', true), '/tasks?list=a%26b&q=%23x%20%2B&includeCompleted=1')
})

test('pruned pages cannot run late handlers or pop their replacement', () => {
  const h = harness(); h.connect(); const app = main(h)
  const client = h.api.pageClient(app)
  client.request('PATCH', '/tasks/a', {importance:'high'}, assert.fail, assert.fail)
  client.request('GET', '/tasks/a', null, assert.fail, assert.fail)
  client.close()
  h.queue.shift().reply(200, {})
  h.queue.shift().reply(404, {error:'NOT_FOUND'})
  assert.match(h.queue.shift().url, /\/state$/)
  const removed = [], active = {}
  const nav = handlers(read('Main.qml'), {opening:false, pages:[active], layout:{removePages:p => removed.push(p)}}, ['back'])
  nav.back({}); assert.equal(removed.length, 0)
  nav.back(active); assert.deepEqual(removed, [active])
})

test('UITK incubator can start Null before the page component finishes loading', () => {
  const incubator = {status:0}, page = {Component:{destruction:{connect(fn){ page.destroy = fn }}}}
  const nav = handlers(read('Main.qml'), {opening:false, pages:[], home:{}, root:{},
    layout:{addPageToNextColumn:() => incubator}, Qt:{resolvedUrl:f => f}, Component:{Null:0,Ready:1,Loading:2,Error:3},
    notify:assert.fail, tr:k => k}, ['openPage'])
  nav.openPage('TasksPage.qml', {})
  incubator.onStatusChanged(2)
  assert.equal(nav.opening, true)
  incubator.object = page
  incubator.onStatusChanged(1)
  assert.equal(nav.pages[0], page)
  page.destroy()
  assert.equal(nav.pages.length, 0)
})

test('a delayed text acknowledgement cannot replace a newer detail projection', () => {
  const requests = [], writer = {flush(ok) { writer.ok = ok }}
  const page = handlers(read('DetailPage.qml'), {
    writer, ready:true, deleting:false, saving:false, leaving:false, revision:0, task:{id:'a'},
    draft:{notes:'new'}, debounce:{stop(){}}, titleField:{}, notes:{}, path:'/tasks/a',
    client:{request(method, path, body, ok) { requests.push(ok) }}
  }, ['reload','flush'])
  page.flush(); page.reload()
  requests.shift()({id:'a', title:'new', dueDate:'2028-02-29'})
  delete page.draft.notes
  writer.ok({id:'a', title:'old'})
  assert.equal(page.task.dueDate, '2028-02-29')
  assert.equal(page.saving, false)
})

test('UITK string picker modes and smoke compilation cover lazy pages and dialogs', () => {
  const mode = read('components/DatePickerDialog.qml').match(/\bmode: (.*)/)[1]
  for (const timeOnly of [true, false]) {
    assert.equal(vm.runInNewContext(mode, {dialog:{timeOnly}}), timeOnly ? 'Hours|Minutes' : 'Years|Months|Days')
  }
  const files = []
  const main = handlers(read('Main.qml'), {Component:{Ready:1}, Qt:{resolvedUrl:f => f,
    createComponent(file) { assert.ok(read(file)); files.push(file); return {status:1} }}}, ['checkComponents'])
  assert.equal(main.checkComponents(), true)
  for (const file of ['DetailPage.qml','WebDavPage.qml','SettingsPage.qml','components/DatePickerDialog.qml']) assert.ok(files.includes(file))
})

test('alarm reconciliation preserves foreign alarms and removes stale and duplicate one-shots', () => {
  const Api = load('api'), Alarm = {OneTime:1, Ready:2}, cancelled = [], saved = []
  const owned = Api.alarmPrefix + 'task', at = 1900000000000
  const alarms = [owned, owned, Api.alarmPrefix + 'stale', 'other', owned].map((message, i) => ({
    type:i === 4 ? 3 : Alarm.OneTime, status:Alarm.Ready, message, date:new Date(at), cancel(){ cancelled.push(i) }
  }))
  const ctx = {Api, Alarm, Date:class extends Date { static now(){ return at-1000 } }, pending:{},
    alarms:{count:alarms.length, get:i => alarms[i]}, factory:{createObject(_, item){return {save(){ saved.push(item) }}}}}
  ctx.manager = ctx
  handlers(read('ReminderManager.qml'), ctx, ['reconcile'])
  ctx.reconcile([{title:'task',reminderAt:at+123}])
  assert.deepEqual(saved, [])
  assert.deepEqual(cancelled, [2,0])
  cancelled.length = 0
  ctx.reconcile([])
  assert.deepEqual(cancelled, [2,1,0])
})

test('sidebar respects smart visibility, mixed order, pinned list and collapsed groups', () => {
  const api = load('api')
  const state = {settings:{collapsedGroups:['g'],autoHideEmptySmartLists:true,smartListVisibility:{all:false}},
    smartCounts:{all:3,myday:1}, lists:[{id:'x'},{id:'y'},{id:'list_default'}], groups:[{id:'g'}],
    sidebar:[{kind:'group',id:'g',listIds:['x']},{kind:'list',id:'y'}]}
  const rows = () => plain(api.sidebar(state)).map(r => r.smart || r.item.id)
  assert.deepEqual(rows(), ['myday','list_default','g','y'])
  state.settings.collapsedGroups = []
  assert.deepEqual(rows(), ['myday','list_default','g','x','y'])
  // My Day stays pinned; Tomorrow is opt-in like core DEFAULT_SETTINGS.
  state.settings = {collapsedGroups:[], smartListVisibility:{myday:false}}
  assert.deepEqual(rows().slice(0, 5), ['myday','important','planned','all','completed'])
  state.settings.smartListVisibility.tomorrow = true
  assert.deepEqual(rows().slice(0, 2), ['myday','tomorrow'])
  assert.equal(api.smartEnabled(undefined, 'tomorrow'), false)
  assert.equal(api.smartEnabled({}, 'planned'), true)
  const tasks = ['later','today','overdue','tomorrow'].map(plannedGroup => ({plannedGroup, importance:plannedGroup === 'later' ? 'high':'normal'}))
  assert.deepEqual(plain(api.filterRows(tasks,0,true)).filter(r => r.heading).map(r => r.heading),['overdue','today','tomorrow','later'])
  assert.equal(api.filterRows(tasks,1,true).length,2)
  assert.equal(api.filterRows(tasks,2,false).length,0)
  assert.deepEqual(plain(api.collapsedSections({}, 'list:custom', false)), ['completed'])
  assert.deepEqual(plain(api.collapsedSections({}, 'smart:myday', false)), ['completed'])
  assert.deepEqual(plain(api.collapsedSections({}, 'smart:tomorrow', false)), ['completed'])
  assert.deepEqual(plain(api.collapsedSections({}, 'smart:important', false)), ['completed'])
  assert.deepEqual(plain(api.collapsedSections({}, 'smart:planned', false)), [])
  assert.deepEqual(plain(api.collapsedSections({}, 'list:custom', true)), [])
  assert.deepEqual(plain(api.collapsedSections({collapsedSections:{'list:custom':[]}}, 'list:custom', false)), [])
  const mixed = [
    {id:'open', importance:'normal', completed:false},
    {id:'done1', importance:'high', completed:true},
    {id:'done2', importance:'normal', completed:true, dueDate:'2026-02-13'}
  ]
  const folded = plain(api.filterRows(mixed, 0, false, ['completed'], false))
  assert.deepEqual(folded.map(r => r.id || r.heading), ['open', 'completed'])
  assert.equal(folded[1].count, 2)
  assert.equal(folded[1].folded, true)
  const expanded = plain(api.filterRows(mixed, 0, false, [], false))
  assert.deepEqual(expanded.map(r => r.id || r.heading), ['open', 'completed', 'done1', 'done2'])
  assert.equal(expanded[1].folded, false)
  assert.deepEqual(plain(api.filterRows(mixed, 1, false, [], false)).map(r => r.id || r.heading), ['completed', 'done1'])
  assert.deepEqual(plain(api.filterRows([mixed[1]], 0, false, ['completed'], false)).map(r => r.id || r.heading), ['completed'])
  assert.deepEqual(plain(api.filterRows([mixed[1], mixed[2]], 0, false, ['completed'], true)).map(r => r.id), ['done1', 'done2'])
  const plannedFolded = plain(api.filterRows(tasks, 0, true, ['overdue'], false))
  assert.equal(plannedFolded[0].heading, 'overdue')
  assert.equal(plannedFolded[0].folded, true)
  assert.equal(plannedFolded[1].heading, 'today')
})

test('native alarms resolve local dates, signed offsets, legacy and multiple reminders, omitting past and done', () => {
  const api = load('api')
  const at = (d,h,m=0) => new Date(2026,0,d,h,m).getTime()
  const alarms = api.reminders([
    {title:'event',startDate:'2026-01-03',startTime:'12:15',dueDate:'2026-01-04',reminders:[
      {kind:'offset',minutes:-15},{kind:'dayOffset',days:-1,time:'16:30'},{kind:'absolute',at:at(1,1)}]},
    {title:'task',dueDate:'2026-01-03',isAllDay:true,reminders:[{kind:'offset',minutes:30}]},
    {title:'legacy',reminderAt:at(4,10)}, {title:'done',completed:true,reminderAt:at(5,12)}
  ], at(1,2))
  assert.deepEqual(Object.values(alarms).map(a => a.at).sort(), [at(2,16,30),at(3,9,30),at(3,12),at(4,10)])
})

test('Chinese system language, default list only, complete bilingual labels and accent validation', () => {
  const t = load('Translation'), emoji = load('Emoji')
  assert.equal(t.language('system','zh_TW.UTF-8'),'zh-CN')
  assert.equal(t.language('system','POSIX'),'en')
  assert.equal(t.language('en','zh-CN'),'en')
  assert.equal(t.listName('zh-CN',{id:'list_default',name:'Tasks'}),'任务')
  assert.equal(t.listName('zh-CN',{id:'custom',name:'Tasks'}),'Tasks')
  for (const pair of Object.values(t.labels)) assert.ok(pair.length === 2 && pair.every(Boolean))
  assert.equal(emoji.accent({theme:{accent:'#abCD00'}}),'#abCD00')
  assert.equal(emoji.accent({theme:{accent:'broken'}}),'')
})
