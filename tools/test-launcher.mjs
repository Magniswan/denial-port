import assert from 'node:assert/strict'
import fs from 'node:fs'
import vm from 'node:vm'

const read = path => fs.readFileSync(new URL(path, import.meta.url), 'utf8')
const source = read('../amr/src/pages/index/manager.js').replace(/^import [^\n]+\n/gm, '')
const calls = [], timers = new Set()
let code = -1, line = '', cancelled = 0, device = { state: 'missing' }, details = {}, receipt = ''
const manager = vm.runInNewContext(source.replace('export default', 'const manager =') + '\nmanager', {
  start: (...args) => { calls.push(args); code = -1; line = '' },
  poll: () => code, log: () => line, cancel: () => { cancelled++ },
  rotation: () => '90',
  setRotation: (workspace, value) => calls.push(['rotation', workspace, value]),
  launcherResult: () => receipt,
  statusResult: () => JSON.stringify(device), displayLayout: () => ({ compact: false }),
  detailsResult: () => JSON.stringify(details), fallbackNotes: JSON.parse(read('../catalog/changelog.json')),
  setInterval: () => { const id = Symbol(); timers.add(id); return id }, clearInterval: id => timers.delete(id),
  $workspace: '/workspace', $dataDir: '/data'
})

function mount(shortcut = false) {
  const page = { ...manager.data(), ...manager.methods, denialShortcut: shortcut }
  for (const [key, getter] of Object.entries(manager.computed)) {
    Object.defineProperty(page, key, { get: () => getter.call(page) })
  }
  manager.mounted.call(page)
  return page
}

const finish = (page, result = 0, message = '') => { code = result; line = message; page.update() }
const page = mount()
assert.deepEqual(calls.at(-1), ['/workspace', '/data', 'status'])
finish(page)
assert.equal(calls.at(-1)[2], 'check')
finish(page, 0, '已是最新版本')
assert.equal(page.message, '已是最新版本')
assert.equal(page.primaryMode, 'install')
const before = calls.length
for (const mode of ['apps', 'probe', 'remove', 'update', 'report', 'assist-local']) page.run(mode)
assert.equal(calls.length, before)
page.run(page.primaryMode)
assert.deepEqual(calls.at(-1), ['/workspace', '/data', 'install'])
line = 'DENIAL_TASK download runtime 1 3 20 120 10 40'
page.update()
assert.equal(page.percent, 25)
page.stop()
finish(page, 143)
assert.equal(cancelled, 1)
assert.equal(page.busy, false)
page.run('install')
device = { state: 'installed', version: '0.1.32' }
finish(page)
assert.equal(calls.at(-1)[2], 'status')
finish(page)
assert.equal(page.primaryMode, 'desktop')
assert.match(page.summary, /0\.1\.32/)
for (const framework of ['', '0.1.49']) {
  for (const launcher of ['', '0.1.41']) {
    details = { framework, launcher, message: '检查完成' }
    page.run('check')
    finish(page)
    assert.equal(page.frameworkUpdate, framework)
    assert.equal(page.launcherUpdate, launcher)
  }
}
page.show('more')
page.updateFramework()
assert.equal(page.view, 'home')
assert.equal(calls.at(-1)[2], 'update')
finish(page, 0, '安装完成')
device.version = '0.1.49'
finish(page)
assert.equal(page.frameworkUpdate, '')
assert.equal(page.launcherUpdate, '0.1.41')
assert.equal(page.message, '安装完成')
page.run('repair')
assert.equal(calls.at(-1)[2], 'repair')
finish(page, 1, 'repair failed')
assert.equal(page.message, 'repair failed')
device = { state: 'repair' }
page.run('status')
finish(page)
assert.equal(page.primaryMode, 'repair')
page.show('history')
assert.equal(calls.at(-1)[2], 'history')
assert.ok(page.note.text)
details = { changelog: [] }
finish(page)
assert.match(page.message, /内置/)
details = { changelog: [{ component: 'framework', version: '0.2.0', title: 'Online', text: 'Release notes' }] }
page.run('history')
finish(page)
assert.equal(page.note.version, '0.2.0')
page.show('storage')
details = { used: 1073741824, reclaimable: 900000000, retained: 173741824, available: 1000000000 }
finish(page)
assert.match(page.spaceSummary, /1.00 GiB/)
page.show('uninstall')
const awaiting = calls.length
page.requestUninstall(true)
assert.equal(calls.length, awaiting) // No destructive action while statistics are loading.
finish(page)
page.requestUninstall(false)
assert.equal(page.view, 'confirm')
assert.equal(calls.length, awaiting)
page.back()
assert.equal(page.view, 'uninstall')
page.requestUninstall(false)
page.confirmUninstall()
assert.equal(calls.at(-1)[2], 'uninstall')
finish(page, 0, 'Denial 已卸载，个人数据已保留')
assert.equal(page.view, 'home')
device = { state: 'missing', launcher: '0.1.35' }
finish(page)
assert.equal(page.primaryMode, 'install')
assert.match(page.message, /已卸载/)
page.show('uninstall')
finish(page)
page.requestUninstall(true)
page.confirmUninstall()
assert.equal(calls.at(-1)[2], 'purge')
finish(page, 1, '个人数据使用了外部目录')
assert.match(page.message, /外部/)
page.show('more')
page.run('launcher')
line = 'DENIAL_TASK download launcher 0 1 0 100 50 100'
page.update()
assert.equal(page.percent, 50)
finish(page, 0, '启动器已是最新版本')
assert.equal(page.message, '启动器已是最新版本')
for (const result of ['启动器正忙，请重试', '', 'installed']) {
  page.launcherUpdate = '0.1.42'
  page.run('launcher')
  finish(page, 0, 'DENIAL_LAUNCHER_PENDING')
  assert.equal(page.busy, true)
  assert.equal(page.transfer, false)
  const beforeApply = calls.length
  const beforeCancel = cancelled
  page.run('launcher')
  page.suspend()
  assert.equal(timers.size, 0)
  page.resume()
  page.update()
  assert.equal(calls.length, beforeApply)
  assert.equal(cancelled, beforeCancel)
  assert.equal(page.busy, true)
  receipt = result
  if (!receipt) page.applyDeadline = 1
  page.update()
  assert.equal(page.busy, false)
  assert.equal(timers.size, 0)
  assert.equal(page.launcherUpdate, receipt === 'installed' ? '' : '0.1.42')
  assert.match(page.message, result === 'installed' ? /安装成功/ : result ? /正忙/ : /未收到安装结果/)
  receipt = ''
}
device = {state: 'installed', version: '0.1.49', launcherFailure: '上次安装失败'}
const retry = mount()
finish(retry)
assert.equal(calls.at(-1)[2], 'check')
details = { launcher: '0.1.42', message: '启动器可更新至 0.1.42' }
finish(retry)
assert.match(retry.message, /上次安装失败.*可更新/)
assert.equal(retry.launcherUpdate, '0.1.42')
// A manual action takes priority over the automatic check and runs after cancellation.
page.run('check')
page.show('storage')
assert.equal(page.queued, 'storage')
finish(page, 143)
assert.equal(calls.at(-1)[2], 'storage')
finish(page)
const cancelledBeforeShortcut = cancelled
device = { state: 'installed', version: '0.1.32' }
const shortcut = mount(true)
assert.equal(calls.at(-1)[2], 'status')
finish(shortcut)
assert.equal(calls.at(-1)[2], 'desktop')
shortcut.suspend()
assert.equal(cancelled, cancelledBeforeShortcut)
shortcut.resume()
assert.equal(timers.size, 1)
shortcut.suspend(true)
assert.equal(cancelled, cancelledBeforeShortcut + 1)
assert.equal(timers.size, 0)
assert.doesNotMatch(read('../amr/src/pages/index/index.vue'), /应用库|移除应用|设备与维护/)
console.log('PASS: launcher actions, offline/online changelog, storage, uninstall confirmation, update progress, cancellation and desktop shortcut')

// Unknown boards must be able to start and reject assistance without an install.
device = { state: 'missing' }
const support = mount()
finish(support, 1, '无法识别设备型号')
for (let round = 0; round < 2; round++) {
  support.enterAssist()
  assert.equal(calls.at(-1)[2], 'assist-poll')
  details = { state: 'closed' }
  finish(support)
  assert.match(support.assistText, /隐私/)
  assert.equal(support.durationLabel, round ? '4 小时' : '1 小时')
  if (!round) support.nextDuration()
  support.run('assist-open')
  assert.equal(calls.at(-1)[2], 'assist-open-14400')
  details = { state: 'waiting', ttl: 300, code: '0081' }
  finish(support)
  assert.equal(support.assist.code, '0081')
  assert.equal(timers.size, 1)
  support.suspend()
  assert.equal(timers.size, 0)
  support.resume()
  assert.equal(calls.at(-1)[2], 'assist-poll')
  details = { state: 'pending', task: 'report', job: 'cafe2200000000af', ttl: 240 }
  finish(support)
  assert.match(support.assistText, /cafe22/)
  if (round) {
    support.allowAssist()
    assert.equal(calls.at(-1)[2], 'assist-allow-cafe2200000000af')
    details = { state: 'sending', ttl: 235 }
    finish(support)
    assert.match(support.assistTitle, /上传/)
    support.run('assist-poll')
    finish(support, 1, '连接超时')
    assert.match(support.assistText, /连接超时/)
    const count = calls.length
    support.allowAssist()
    assert.equal(calls.length, count)
  }
  support.endAssist()
  assert.equal(calls.at(-1)[2], 'assist-close')
  details = { state: 'closed' }
  finish(support)
  assert.equal(support.view, 'home')
  assert.equal(timers.size, 0)
}
assert.doesNotMatch(read('../amr/src/pages/index/index.vue'), /上报诊断|生成本机适配报告/)
const layoutSource = read('../amr/src/layout.js').replace(/^import [^\n]+\n/gm, '').replace('export function', 'function')
for (const [width, height] of [[960,266], [266,960], [640,480], [800,200]]) {
  const layout = vm.runInNewContext(layoutSource + '\ndisplayLayout()', {
    displayConfig: () => JSON.stringify({ screen: { width, height } })
  })
  assert.ok(layout.height >= (layout.compact ? 379 : 199))
}
console.log('PASS: unknown board, two assistance sessions, lifecycle, rejection, job binding and layout geometry')


device = { state: 'missing', assist: 'active', welcome: 'due' }
const afterBoot = mount()
finish(afterBoot)
assert.equal(calls.at(-1)[2], 'check')
finish(afterBoot)
assert.equal(afterBoot.view, 'home')
assert.doesNotMatch(read('../amr/src/pages/index/index.vue'), /启动偏好|开机自动/)
afterBoot.enterAssist()
finish(afterBoot, 75, '上次的网络异常')
assert.match(afterBoot.assistTitle, /正忙/)
assert.match(afterBoot.assistText, /另一项任务/)
afterBoot.endAssist()
assert.equal(afterBoot.view, 'home')
assert.equal(calls.at(-1)[2], 'assist-poll')
assert.equal(afterBoot.assistActive, true)
afterBoot.enterAssist()
finish(afterBoot, 1, '连接超时')
afterBoot.endAssist()
assert.equal(afterBoot.view, 'home')
assert.equal(calls.at(-1)[2], 'assist-poll')
afterBoot.enterAssist()
afterBoot.endAssist()
assert.equal(afterBoot.queued, '')
finish(afterBoot, 143)
assert.equal(calls.at(-1)[2], 'assist-poll')
afterBoot.enterAssist()
finish(afterBoot, 1, '连接超时')
afterBoot.revokeAssist()
assert.equal(calls.at(-1)[2], 'assist-close')
details = {state:'closed'}
finish(afterBoot)
assert.equal(afterBoot.assistActive, false)
afterBoot.enterAssist()
details = { state:'paused', code:'0081', ttl:3600 }
finish(afterBoot)
assert.equal(afterBoot.assist.code, '0081')
assert.match(afterBoot.assistTitle,/断开/)
assert.match(afterBoot.timeLeft,/1 小时/)
afterBoot.leaveAssist()
assert.equal(afterBoot.view, 'home')
assert.equal(afterBoot.assistActive, true)
assert.equal(timers.size, 0)
console.log('PASS: no automatic assistance on startup, explicit navigation preserves authorization')

afterBoot.enterAssist()
details = { state: 'closed' }
finish(afterBoot)
assert.match(afterBoot.assistText, /任意 shell 命令.*无需逐条确认/)
assert.match(afterBoot.assistText, /修改或删除文件/)
assert.match(afterBoot.assistText, /90 天/)
details = { state: 'pending', shell: true, task: 'shell', command: 'echo hello', job: 'cafe2200000000af', ttl: 900 }
afterBoot.run('assist-poll')
finish(afterBoot)
assert.match(afterBoot.assistText, /无需逐条确认/)
assert.match(afterBoot.assistText, /echo hello/)
const shellCalls = calls.length
afterBoot.allowAssist()
assert.equal(calls.length, shellCalls)
details.state = 'ready'
afterBoot.run('assist-poll')
finish(afterBoot)
assert.doesNotMatch(afterBoot.assistText, /echo hello/)
console.log('PASS: session-wide shell consent explains permissions and needs no per-command action')

{
  const settings = mount()
  finish(settings)
  settings.show('more')
  assert.equal(settings.rotation, '90')
  settings.setRotation('270')
  assert.equal(settings.rotation, '270')
  assert.deepEqual(calls.at(-1), ['rotation', '/workspace', '270'])
  console.log('PASS: read and save panel orientation from More')
}

{
  const pen = mount()
  finish(pen)
  finish(pen)
  for (let i = 0; i < 2; i++) {
    pen.show('feedback')
    pen.sendSupport('feedback')
    assert.match(pen.supportHint, /请先/)
    pen.feedbackText = '  测试问题  '
    pen.contact = 'user@example.org'
    pen.sendSupport('feedback')
    assert.deepEqual(JSON.parse(calls.at(-1)[3]), { action:'feedback', body:{message:'测试问题', contact:'user@example.org'} })
    details = {id:42}
    finish(pen)
    assert.equal(pen.sent,42)
    assert.equal(pen.feedbackText,'')
    pen.leaveSupport()
    pen.show('donate')
    pen.pickAmount('200.01')
    pen.sendSupport('donate')
    assert.match(pen.supportHint, /200/)
    pen.pickAmount('1.23')
    pen.pickMethod('alipay')
    pen.sendSupport('donate')
    assert.deepEqual(JSON.parse(calls.at(-1)[3]), {action:'donate',body:{cents:123,method:'alipay'}})
    details = {id:'order',qr:'file:///payment.png'}
    finish(pen)
    assert.ok(pen.payTimer)
    pen.suspend()
    assert.equal(pen.payTimer,null)
    pen.resume()
    pen.sendSupport('status')
    assert.equal(JSON.parse(calls.at(-1)[3]).body.id,'order')
    if (i === 0) {
      details = {paid:true}
      finish(pen)
      assert.equal(pen.payment.paid,true)
    }
    pen.leaveSupport()
    if (i) finish(pen,143)
    assert.equal(pen.payTimer,null)
    assert.equal(pen.view,'more')
    assert.equal(pen.payment,null)
  }
  console.log('PASS: pen feedback, amount validation, channel, status, cancellation and re-entry')
}
