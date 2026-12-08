import assert from 'node:assert/strict'
import fs from 'node:fs'
import vm from 'node:vm'

const read = path => fs.readFileSync(new URL(path, import.meta.url), 'utf8')
const source = read('../amr/src/pages/index/manager.js').replace(/^import [^\n]+\n/gm, '')
const calls = [], timers = new Set()
let code = -1, line = '', cancelled = 0, device = { state: 'missing' }
const manager = vm.runInNewContext(source.replace('export default', 'const manager =') + '\nmanager', {
  start: (...args) => { calls.push(args); code = -1; line = '' },
  poll: () => code, log: () => line, cancel: () => { cancelled++ },
  statusResult: () => JSON.stringify(device), displayLayout: () => ({ compact: false }),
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
page.run('report')
finish(page, 0, '诊断编号 0123456789abcdef')
assert.equal(page.message, '诊断编号 0123456789abcdef')
assert.equal(page.primaryMode, 'install')
const before = calls.length
for (const mode of ['apps', 'launcher', 'probe', 'remove', 'update']) page.run(mode)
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
page.run('repair')
assert.equal(calls.at(-1)[2], 'repair')
finish(page, 1, 'repair failed')
assert.equal(page.message, 'repair failed')
device = { state: 'repair' }
page.run('status')
finish(page)
assert.equal(page.primaryMode, 'repair')
device = { state: 'installed', version: '0.1.32' }
const shortcut = mount(true)
assert.equal(calls.at(-1)[2], 'status')
finish(shortcut)
assert.equal(calls.at(-1)[2], 'desktop')
shortcut.suspend()
assert.equal(cancelled, 1)
shortcut.resume()
assert.equal(timers.size, 1)
shortcut.suspend(true)
assert.equal(cancelled, 2)
assert.equal(timers.size, 0)
assert.doesNotMatch(read('../amr/src/pages/index/index.vue'), /应用库|移除应用|设备与维护|更新启动器/)
console.log('PASS: framework-only launcher, install, repair, progress, cancellation and desktop shortcut')
