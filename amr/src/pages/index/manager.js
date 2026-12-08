import { start, poll, cancel, log, statusResult } from 'denial_port'
import { displayLayout } from '../../layout.js'

const actions = { status: '读取框架状态', install: '正在安装框架', repair: '正在修复框架', desktop: '正在进入桌面',
  check: '正在检查更新', report: '正在上报诊断' }
const stages = { check: '检查组件', connect: '连接服务器', resume: '继续下载', download: '下载组件',
  verify: '校验文件', install: '安装组件', ready: '组件就绪', configure: '配置桌面' }

export default {
  data() {
    return { compact: displayLayout().compact, state: '', version: '', message: '',
      operation: '', busy: false, stopping: false, openOnReady: false, checked: false, queued: '', percent: null, timer: null }
  },
  computed: {
    installed() { return this.state === 'installed' || this.state === 'legacy' },
    primaryMode() { return this.installed ? 'desktop' : this.state === 'repair' ? 'repair' : this.state === 'missing' ? 'install' : 'status' },
    primaryLabel() { return { desktop: '进入桌面', repair: '修复框架', install: '安装框架', status: '重新读取' }[this.primaryMode] },
    summary() {
      if (this.installed) return this.version ? '已安装 · ' + this.version : '框架已安装'
      return { repair: '框架需要修复', missing: '框架尚未安装' }[this.state] || ''
    },
    transfer() { return this.operation === 'install' || this.operation === 'repair' }
  },
  mounted() {
    this.openOnReady = Boolean(this.denialShortcut)
    this.run('status')
  },
  beforeDestroy() { this.suspend(true) },
  methods: {
    run(mode) {
      if (this.busy && this.operation === 'check' && mode !== 'check' && actions[mode]) {
        this.queued = mode
        this.stop()
        return
      }
      if (this.busy || !Object.prototype.hasOwnProperty.call(actions, mode)) return
      this.operation = mode
      this.stopping = false
      this.percent = null
      this.message = actions[mode]
      try {
        start(this.denialWorkspace || globalThis.$workspace, this.denialDataDir || globalThis.$dataDir || $falcon.$dataDir, mode)
        this.busy = true
        this.watchWorker()
      } catch (error) { this.message = String(error.message || error) }
    },
    watchWorker() {
      if (this.timer === null && this.busy) this.timer = setInterval(() => this.update(), 250)
    },
    update() {
      const code = poll()
      const line = log()
      if (code < 0) {
        if (!line || this.stopping) return
        const packet = /^DENIAL_TASK (\w+) [a-z0-9.-]+ (\d+) (\d+) (\d+) (\d+) (\d+) (\d+)$/.exec(line)
        if (packet && stages[packet[1]]) {
          const total = Number(packet[5]), done = Number(packet[4]) + Number(packet[6])
          this.percent = total > 0 ? Math.min(100, Math.floor(done * 100 / total)) : null
          this.message = stages[packet[1]]
        } else if (this.transfer && !line.startsWith('DENIAL_')) this.message = line
        return
      }
      clearInterval(this.timer)
      this.timer = null
      this.busy = false
      this.percent = null
      if (this.queued) {
        const next = this.queued
        this.queued = ''
        this.run(next)
        return
      }
      if (code !== 0) {
        this.message = this.stopping ? '已停止，可以重试' : code === 75 ? '有另一项任务正在进行' :
          /^DENIAL_SESSION_RESTORED\b/.test(line) ? '系统桌面已恢复，可上报诊断排查退出原因' : line || '操作失败（' + code + '）'
        return
      }
      if (this.operation === 'report' || this.operation === 'check') {
        this.message = line
        return
      }
      if (this.operation === 'status') {
        try {
          const device = JSON.parse(statusResult())
          this.state = device.state
          this.version = device.version || ''
          this.message = ''
          const open = this.openOnReady && this.installed
          this.openOnReady = false
          if (open) this.run('desktop')
          else if (!this.checked) {
            this.checked = true
            this.run('check')
          }
        } catch (_) { this.message = '状态读取失败，请重试' }
      } else {
        this.run('status')
      }
    },
    stop() {
      if (!this.busy || this.stopping) return
      this.stopping = true
      this.message = '正在停止'
      cancel()
    },
    suspend(unload) {
      this.queued = ''
      clearInterval(this.timer)
      this.timer = null
      if (unload || this.operation !== 'desktop') this.stop()
    },
    resume() { this.watchWorker() }
  }
}
