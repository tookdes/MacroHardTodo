const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const qml = path.join(__dirname, '../qml')
const source = fs.readFileSync(path.join(qml, 'js/Forms.js'), 'utf8')
const forms = {}
vm.runInNewContext(source, forms)
const json = value => JSON.parse(JSON.stringify(value))

test('form labels are bilingual, UTF-8, and preserve user-entered list names', () => {
    assert.doesNotMatch(source, /[\u0000\ufffd]|\?\?\?/)
    assert.ok((source.match(/[\u4e00-\u9fff]/g) || []).length > 200)
    for (const pair of Object.values(forms.words)) {
        assert.equal(pair.length, 2)
        assert.ok(pair.every(s => s.trim()))
    }
    for (const file of ['SettingsPage','WebDavPage','DetailPage','components/ProfileDialog','components/ContentHubPicker','components/DatePickerDialog','components/RepeatDialog','components/ReminderDialog']) {
        const body = fs.readFileSync(path.join(qml, file + '.qml'), 'utf8')
        for (const [, key] of body.matchAll(/\btr\('([^']+)'\)/g)) assert.ok(forms.words[key], key)
    }
    assert.equal(forms.listName('en', {id:'list_default', name:'任务'}), 'Tasks')
    assert.equal(forms.listName('zh-CN', {id:'other', name:'Tasks'}), 'Tasks')
    assert.equal(forms.listName('zh-CN', {id:'list_default', name:'Work'}), 'Work')
    assert.equal(forms.weekdays('en')[0], 'Sun')
    assert.equal(forms.t('zh-CN', 'cn_workday'), '中国法定工作日')
})

test('detail opens and deletes children under their owning task and locks range dates', () => {
    const detail = fs.readFileSync(path.join(qml, 'DetailPage.qml'), 'utf8')
    for (const key of ['steps', 'attachments']) {
        assert.ok(detail.includes(`page.path + '/${key}/' + encodeURIComponent(modelData.id)`))
    }
    assert.match(detail, /isEvent: task.kind === 'event'\s*\n/)
    assert.ok(detail.includes('readOnlySchedule: isEvent || !!task.startDate'))
    for (const line of detail.split('\n').filter(s => s.includes('onClicked: page.pick('))) {
        assert.ok(line.includes('enabled: !page.readOnlySchedule'))
    }
})

test('dates round-trip in local time, including midnight and a leap day', () => {
    const date = forms.localDate('2028-02-29', '00:03')
    assert.equal(forms.dateKey(date), '2028-02-29')
    assert.equal(forms.clock(date), '00:03')
    assert.equal(forms.clock(forms.localDate('2028-02-29')), '09:00')
})

test('recurrence uses zero-based months and clears obsolete constraints without resetting series progress', () => {
    const yearly = forms.repeatPatch('yearly', 'schedule', '2', [0], '31', '1', '2031-01-31', '5')
    assert.deepEqual(json(yearly), {freq:'yearly', basis:'schedule', interval:2, byWeekday:null, anchorDay:31, anchorMonth:0, endDate:'2031-01-31', totalOccurrences:5})
    const weekly = forms.repeatPatch('weekly', 'schedule', '2', [0,3], '31', '1', '', '')
    assert.deepEqual(json(weekly.byWeekday), [0,3])
    assert.equal(weekly.anchorMonth, null)
    const work = forms.repeatPatch('cn_workday', 'completion', '1', [0], '1', '1', '', '')
    assert.deepEqual(json(work), {freq:'cn_workday', basis:'completion', interval:1, byWeekday:null, anchorDay:null, anchorMonth:null, endDate:null, totalOccurrences:null})
})

test('text save acknowledgement never clears newer typing or resends a task projection', () => {
    const draft = {title:'old', notes:'save', steps:[], kind:'event'}
    const sent = forms.textPatch(draft)
    draft.notes = 'save me'
    forms.acknowledge(draft, sent)
    assert.deepEqual(json(sent), {title:'old', notes:'save'})
    assert.deepEqual(json(forms.textPatch(draft)), {notes:'save me'})
    draft.notes = ''
    assert.deepEqual(json(forms.textPatch(draft)), {notes:''})
})

test('layout removal flushes the latest draft after in-flight saves, even after errors', () => {
    for (const fail of [false, true]) {
        const writes = []
        const draft = {notes:'old'}
        const writer = forms.textWriter({request(method, path, body, ok, error) {
            writes.push({method, path, body, ok, error})
        }}, '/tasks/1', draft)
        writer.flush(assert.fail, assert.fail)
        draft.notes = 'latest'
        writer.detach()
        assert.equal(writes.length, 1)
        if (fail) writes[0].error()
        else writes[0].ok()
        assert.equal(writes.length, 2)
        assert.equal(writes[1].method, 'PATCH')
        assert.equal(writes[1].path, '/tasks/1')
        assert.deepEqual(json(writes[1].body), {notes:'latest'})
        writes[1].ok()
        assert.deepEqual(draft, {})
    }
})

test('deleting a page detaches in-flight text writes without recreating the deleted draft', () => {
    const writes = [], draft = {notes:'before'}
    const writer = forms.textWriter({request(method, path, body, ok) { writes.push(ok) }}, '/tasks/a', draft)
    writer.flush(assert.fail, assert.fail)
    draft.notes = 'after'
    writer.detach(true)
    writes[0]()
    assert.equal(writes.length, 1)
})

test('multiple reminder patches follow bridge allow-list and handle legacy or unsupported data', () => {
    const items = forms.reminders({reminderAt:123})
    items.push({kind:'offset', minutes:-5, extra:true}, {kind:'dayOffset', days:1, time:'08:00'})
    assert.deepEqual(json(forms.reminderPatch(items)), {reminders:[{kind:'absolute', at:123}, {kind:'offset', minutes:-5}, {kind:'dayOffset', days:1, time:'08:00'}]})
    assert.equal(forms.reminders({reminders:items, reminderAt:456}), items)
    assert.equal(forms.reminderPatch([{kind:'future'}]), null)
    assert.equal(forms.without(items, 1).length, 2)
    assert.equal(items.length, 3)
    assert.deepEqual(json(forms.reminderPatch([])), {reminders:[]})
})

test('tag additions are immutable and deduplicated case-insensitively', () => {
    const tags = ['Home']
    assert.deepEqual(forms.tagsWith(tags, ' #home '), tags)
    assert.deepEqual(forms.tagsWith(tags, '#工作'), ['Home','工作'])
    assert.deepEqual(tags, ['Home'])
})

test('blank credentials are omitted unless explicitly cleared; never trim secrets', () => {
    const keep = forms.config(' https://example.invalid/ ', ' user ', '', '', true, true, false, false)
    assert.deepEqual(json(keep), {webdavUrl:'https://example.invalid/', webdavUser:'user', webdavEncrypt:true, webdavAutoSyncOnChange:true, webdavAllowInsecure:false})
    const clear = forms.config('', '', '', '', false, false, false, true)
    assert.equal(clear.webdavPassword, null)
    assert.equal(clear.webdavPassphrase, null)
    const replace = forms.config('https://example.invalid/', 'user', ' p ', ' k ', true, false, false, false)
    assert.equal(replace.webdavPassword, ' p ')
    assert.equal(replace.webdavPassphrase, ' k ')
})
