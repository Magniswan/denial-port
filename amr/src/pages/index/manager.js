import { start, poll, cancel, log, statusResult, detailsResult, launcherResult, rotation, setRotation } from 'denial_port'
import { displayLayout } from '../../layout.js'
import globalModule from 'global'
import fallbackNotes from '../../changelog.json'

const durations = [900, 3600, 14400, 43200, 86400]
const taskBusy = '有另一项任务正在进行，请稍后重试'
const tasks = { hardware: '硬件与驱动信息', logs: '近期错误摘要', report: '适配报告（硬件及近期错误摘要）', shell: '远程 shell 命令' }
const actions = {
  support: '正在连接',
  update: '正在更新框架',
  'assist-poll': '正在读取协助状态', 'assist-open': '正在生成并上传报告',
  'assist-allow': '正在提交授权', 'assist-close': '正在结束协助', status: '读取框架状态', install: '正在安装框架', repair: '正在修复框架', desktop: '正在进入桌面',
  check: '正在检查更新', launcher: '正在更新启动器',
  history: '正在读取在线更新日志', storage: '正在统计空间占用', uninstall: '正在卸载 Denial', purge: '正在卸载并清除数据' }
const stages = { check: '检查组件', connect: '连接服务器', resume: '继续下载', download: '下载组件',
  verify: '校验文件', install: '安装组件', ready: '组件就绪', configure: '配置桌面' }

export default {
  data() {
    const layout = displayLayout()
    return { compact: layout.compact, durationIndex: 1, assist: { state: 'closed' }, assistActive: false, assistTimer: null, hidden: false,
      assistError: '', seconds: 0, refreshIn: 0, ending: false, state: '', version: '', launcherVersion: '', message: '',
      frameworkUpdate: '', launcherUpdate: '', applyDeadline: 0, launcherFailure: '',
      rotation: '',
      feedbackText: '', contact: '', amount: '5', method: 'wxpay', supportHint: '', sent: 0,
      payment: null, supportAction: '', payTimer: null, supportStarted: 0,
      detailWidth: (layout.viewport || 750) - 56, detailHeight: Math.max(70, (layout.height || 200) - (layout.compact ? 260 : 112)),
      view: 'home', notes: fallbackNotes, noteIndex: 0, space: null, clearData: false, notice: '',
      operation: '', busy: false, stopping: false, openOnReady: false, checked: false, queued: '', percent: null, timer: null }
  },
  computed: {
    durationLabel() { return ['15 分钟', '1 小时', '4 小时', '12 小时', '24 小时'][this.durationIndex] },
    assistBackOnly() {
      return this.assist.state === 'closed' && !(this.busy && this.operation === 'assist-open')
    },
    timeLeft() {
      const minutes = Math.ceil(this.seconds / 60)
      if (this.seconds < 60) return this.seconds + ' 秒'
      return (minutes >= 60 ? Math.floor(minutes / 60) + ' 小时 ' : '') + (minutes % 60 ? minutes % 60 + ' 分钟' : '')
    },
    assistTitle() {
      if (this.ending) return '正在结束协助'
      if (this.busy && this.operation === 'assist-open') return '正在生成并上传报告'
      if (this.assistError === taskBusy) return '启动器正忙'
      if (this.assistError) return '连接中断'
      if (this.assist.shell && this.assist.state === 'pending') return '正在处理远程任务'
      if (this.assist.shell && this.assist.state === 'sending') return '正在执行远程任务'
      return { closed: '允许远程控制？', waiting: '等待管理员配对', pending: '管理员申请读取', sending: '已授权 · 正在上传', ready: '已连接', paused: '管理员已断开', revoking: '待联网撤销', failed: '上传未确认' }[this.assist.state]
    },
    assistText() {
      if (this.assistError) return this.assistError
      const a = this.assist
      if (a.shell && ['waiting', 'ready', 'paused', 'pending', 'sending'].includes(a.state)) {
        const active = a.state === 'pending' || a.state === 'sending'
        return '已授权远程 shell，无需逐条确认。退出启动器仍有效，可随时撤销。剩余 ' + this.timeLeft + (active && a.command ? '。当前命令：' + a.command : '')
      }
      if (a.state === 'revoking') return '本机已停止。请保持此页联网重试，服务器确认前原码仍有效，最多剩余 ' + this.timeLeft
      if (a.state === 'waiting' || a.state === 'ready' || a.state === 'paused') return (a.code ? '原码可重复查看本次报告' : '旧版会话') + ' · 剩余 ' + this.timeLeft
      if (a.state === 'pending') return tasks[a.task] + ' · 请与对方核对 ' + a.job.slice(0, 6)
      if (a.state === 'sending') return '退出启动器后仍会完成本次任务。结束协助可撤销后续上传。'
      if (a.state === 'failed') return '本机任务已中断或结果未确认。请联系管理员断开后重新连接，或撤销授权。'
      return '确认即上传适配报告并允许管理员在所选时长内执行任意 shell 命令，无需逐条确认。命令以启动器权限运行，可能读取隐私、修改或删除文件。退出后仍有效，可随时撤销，到期停止。命令及输出上传并保留 90 天，输出可能含隐私。仅向信任的管理员提供配对码。'
    },
    installed() { return this.state === 'installed' || this.state === 'legacy' },
    primaryMode() { return this.installed ? 'desktop' : this.state === 'repair' ? 'repair' : this.state === 'missing' ? 'install' : 'status' },
    primaryLabel() { return { desktop: '进入桌面', repair: '修复框架', install: '安装框架', status: '重新读取' }[this.primaryMode] },
    summary() {
      if (this.installed) return this.version ? '已安装 · ' + this.version : '框架已安装'
      return { repair: '框架需要修复', missing: '框架尚未安装' }[this.state] || ''
    },
    transfer() { return ['install', 'update', 'repair', 'launcher'].includes(this.operation) },
    available() { return !this.busy || this.operation === 'check' },
    note() { return this.notes[this.noteIndex] || null },
    heading() { return { more: '更多', history: '更新日志', storage: '空间占用', uninstall: '卸载 Denial', confirm: '确认卸载' }[this.view] || 'Denial 桌面' },
    spaceSummary() {
      if (!this.space) return ''
      return '已占用 ' + this.size(this.space.used) + ' · 保留数据卸载可释放约 ' + this.size(this.space.reclaimable)
    }
  },
  mounted() {
    this.openOnReady = Boolean(this.denialShortcut)
    this.run('status')
  },
  beforeDestroy() { this.suspend(true) },
  methods: {
    pickAmount(value) {
      if (this.available && !this.queued) { this.amount = value; this.supportHint = '' }
    },
    pickMethod(value) {
      if (this.available && !this.queued) { this.method = value; this.supportHint = '' }
    },
    closeEditor() {
      const edit = this._editor
      if (!edit) return
      this._editor = null
      clearTimeout(edit.timer)
      try { edit.system.textEditFinished.off(edit.done) } catch (_) {}
      try { if (edit.uuid) edit.system.closeTextEdit(edit.uuid) } catch (_) {}
    },
    editField(field) {
      if (!this.available || this.queued || this._editor) return
      const hints = { feedbackText: '请写下问题或建议', contact: '邮箱或 QQ（选填）', amount: '输入 1 至 200 元' }
      const max = field === 'feedbackText' ? 1000 : field === 'contact' ? 120 : 6
      try {
        const system = new globalModule.Global()
        const edit = { system, uuid: '', timer: null, pending: [] }
        this._editor = edit
        edit.done = (uuid, value) => {
          if (this._editor !== edit || !uuid || edit.timer !== null) return
          if (!edit.uuid) { edit.pending.push([uuid, value]); return }
          if (edit.uuid !== uuid) return
          edit.timer = setTimeout(() => {
            if (this._editor !== edit) return
            this.closeEditor()
            try {
              const result = typeof value === 'string' ? JSON.parse(value) : value
              if (!result || result.editConfirmed !== true) return
              const raw = result.text === undefined ? result.value : result.text
              const text = typeof raw === 'string' ? raw : raw && (raw.value || raw.text || '')
              if (typeof text !== 'string') return
              this[field] = text.trim().slice(0, max)
              this.supportHint = ''
            } catch (_) { this.supportHint = '输入未保存，请重新编辑' }
          }, 50)
        }
        system.textEditFinished.on(edit.done)
        edit.uuid = system.startTextEdit(JSON.stringify({
          text: this[field], placeholder: hints[field], maxlength: max, inputType: 'EnUSPreferred',
          autofocus: true, showCursor: true, confirmButtonDisabledOnTextEmpty: false,
          multiLinesEditVisible: field === 'feedbackText', enterButtonText: '完成'
        }))
        if (!edit.uuid) throw new Error()
        edit.pending.forEach(pair => edit.done(pair[0], pair[1]))
      } catch (_) {
        this.closeEditor()
        this.supportHint = '输入法未打开，请重试'
      }
    },
    stopPaymentTimer() {
      if (this.payTimer !== null) clearInterval(this.payTimer)
      this.payTimer = null
    },
    watchPayment() {
      this.stopPaymentTimer()
      if (this.hidden || this.view !== 'donate' || !this.payment || this.payment.paid) return
      this.payTimer = setInterval(() => {
        if (Date.now() - this.supportStarted > 300000) {
          this.stopPaymentTimer()
          this.supportHint = '请手动查询是否到账'
        } else if (!this.busy) this.sendSupport('status')
      }, 15000)
    },
    leaveSupport() {
      if (this.queued === 'support') this.queued = ''
      if (this.busy && this.operation === 'support') {
        this.stop()
        this.view = 'more'
      }
      this.stopPaymentTimer()
      this.closeEditor()
      this.supportHint = ''
      this.sent = 0
      this.payment = null
      if (this.view !== 'more') this.back()
    },
    sendSupport(action) {
      if (!this.available || this.queued || this._editor) return
      if (action === 'feedback') {
        if (!this.feedbackText.trim()) { this.supportHint = '请先填写反馈内容'; return }
      } else if (action === 'donate') {
        if (!/^\d{1,3}(\.\d{1,2})?$/.test(this.amount) || Number(this.amount) < 1 || Number(this.amount) > 200) {
          this.supportHint = '请输入 1 至 200 元，最多两位小数'
          return
        }
      } else if (!this.payment || this.payment.paid) return
      this.supportAction = action
      this.supportHint = { feedback: '正在提交…', donate: '正在生成付款码…', status: '正在查单…' }[action]
      this.run('support')
    },
    supportPayload() {
      const action = this.supportAction
      const body = action === 'feedback' ? { message: this.feedbackText.trim(), contact: this.contact.trim() } :
        action === 'donate' ? { cents: Math.round(Number(this.amount) * 100), method: this.method } : { id: this.payment.id }
      return JSON.stringify({ action, body })
    },
    finishSupport(code, line) {
      this.operation = ''
      const action = this.supportAction
      this.supportAction = ''
      if (this.view !== 'feedback' && this.view !== 'donate') return
      if (code) {
        this.supportHint = action === 'status' ? '查单失败，请稍后再查，勿重复付款' : (line || '连接失败，请重试').slice(0, 25)
        return
      }
      try {
        const result = JSON.parse(detailsResult())
        if (action === 'feedback' && result.id > 0) {
          this.sent = result.id
          this.feedbackText = this.contact = this.supportHint = ''
        } else if (action === 'donate' && result.qr && result.id) {
          this.payment = result
          this.supportStarted = Date.now()
          this.supportHint = '等待付款 · 自动查单'
          this.watchPayment()
        } else if (action === 'status' && typeof result.paid === 'boolean') {
          if (result.paid) {
            this.payment = { paid: true }
            this.stopPaymentTimer()
          }
          this.supportHint = result.paid ? '已到账，感谢支持' : '等待付款 · 请勿重复支付'
        } else throw new Error()
      } catch (_) { this.supportHint = '未能确认结果，请稍后查询' }
    },
    updateFramework() {
      if (!this.installed || !this.available) return
      this.view = 'home'
      this.run('update')
    },
    readRotation() {
      try {
        this.rotation = rotation(this.denialWorkspace || globalThis.$workspace) || ''
      } catch (error) {
        this.rotation = ''
      }
    },

    setRotation(value) {
      const workspace = this.denialWorkspace || globalThis.$workspace
      try {
        setRotation(workspace, value)
        this.rotation = value
        this.message = '屏幕方向已保存，退出桌面后重新进入生效'
      } catch (error) {
        this.message = '无法保存屏幕方向'
      }
    },

    repair() {
      this.view = 'home'
      this.run('repair')
    },
    nextDuration() { this.durationIndex = (this.durationIndex + 1) % durations.length },
    enterAssist() {
      if (!this.available) return
      this.view = 'assist'
      this.assistError = ''
      this.message = ''
      this.run('assist-poll')
    },
    allowAssist() {
      if (this.assist.shell) return
      if (this.view !== 'assist' || this.busy || this.ending || this.assistError ||
          this.assist.state !== 'pending' || this.seconds <= 0 || !tasks[this.assist.task]) return
      this.run('assist-allow')
    },
    leaveAssist() {
      if (this.busy || !['waiting', 'paused', 'ready'].includes(this.assist.state)) return
      this.stopAssistTimer()
      this.view = 'home'
      this.message = '已保留授权，再次进入远程协助可查看配对码或撤销'
    },
    leaveRevocation() {
      if (this.busy || this.assist.state !== 'revoking') return
      this.stopAssistTimer()
      this.view = 'home'
      this.message = '待联网撤销，原码可能仍有效，请重新进入协助页重试'
    },
    endAssist() {
      if (this.view !== 'assist' || this.ending) return
      if (this.assistBackOnly) {
        if (this.queued === 'assist-poll') this.queued = ''
        if (this.busy && this.operation === 'assist-poll') this.stop()
        this.view = 'home'
        this.message = ''
        return
      }
      this.revokeAssist()
    },
    revokeAssist() {
      if (this.view !== 'assist' || this.ending) return
      this.ending = true
      this.stopAssistTimer()
      if (this.busy) {
        this.queued = 'assist-close'
        if (this.operation !== 'assist-allow') this.stop()
      } else this.run('assist-close')
    },
    stopAssistTimer() {
      clearInterval(this.assistTimer)
      this.assistTimer = null
    },
    watchAssist() {
      this.stopAssistTimer()
      if (this.hidden || this.view !== 'assist' || this.assist.state === 'closed' || this.ending) return
      this.refreshIn = this.assist.state === 'sending' ? 2 : this.assist.state === 'pending' ? 15 : 5
      this.assistTimer = setInterval(() => {
        this.seconds = Math.max(0, this.seconds - 1)
        if (this.busy) return
        if (!this.seconds && this.assist.state !== 'sending') { this.endAssist(); return }
        if (--this.refreshIn <= 0) {
          this.refreshIn = 5
          this.run('assist-poll')
        }
      }, 1000)
    },
    finishAssist(code, line) {
      this.ending = false
      this.message = ''
      this.assistError = ''
      try {
        if (code === 75) throw new Error(taskBusy)
        if (code) throw new Error(line || '请检查网络后重试')
        const state = JSON.parse(detailsResult())
        if (state.state === 'pending' && (!tasks[state.task] || !/^[0-9a-f]{16}$/.test(state.job))) throw new Error('无效的协助请求')
        this.assist = state
        this.assistActive = state.state !== 'closed'
        this.seconds = state.ttl || 0
        if (this.operation === 'assist-close' && state.state === 'closed') {
          this.view = 'home'
          this.message = '远程协助已关闭'
        }
      } catch (error) { this.assistError = String(error.message || error) }
      this.watchAssist()
    },
    size(bytes) {
      const value = Math.max(0, Number(bytes) || 0)
      return value >= 1073741824 ? (value / 1073741824).toFixed(2) + ' GiB' : (value / 1048576).toFixed(1) + ' MiB'
    },
    show(view) {
      if (!this.available) return
      this.view = view
      if (view === 'feedback' || view === 'donate') this.supportHint = ''
      this.notice = ''
      if (view === 'more') this.readRotation()
      if (view === 'history') { this.noteIndex = 0; this.run('history') }
      if (view === 'storage' || view === 'uninstall') { this.space = null; this.run('storage') }
    },
    back() {
      if (this.busy && !['check', 'history', 'storage'].includes(this.operation)) return
      if (this.busy && this.operation !== 'check') this.stop()
      this.view = this.view === 'more' ? 'home' : this.view === 'confirm' ? 'uninstall' : 'more'
    },
    requestUninstall(clearData) {
      if (this.busy || !this.space) return
      this.clearData = clearData
      this.view = 'confirm'
    },
    confirmUninstall() {
      if (this.view !== 'confirm' || this.busy) return
      this.run(this.clearData ? 'purge' : 'uninstall')
    },
    run(mode) {
      if (mode === 'update' && !this.installed) return
      if (this.busy && this.operation === 'check' && mode !== 'check' && actions[mode]) {
        this.queued = mode
        this.stop()
        return
      }
      if (this.busy || !Object.prototype.hasOwnProperty.call(actions, mode)) return
      this.operation = mode
      this.stopping = false
      this.percent = null
      if (mode !== 'support' && !mode.startsWith('assist-')) this.message = actions[mode]
      try {
        const action = mode === 'assist-allow' ? mode + '-' + this.assist.job :
          mode === 'assist-open' ? mode + '-' + durations[this.durationIndex] : mode
        if (mode === 'support') start(this.denialWorkspace || globalThis.$workspace, this.denialDataDir || globalThis.$dataDir || $falcon.$dataDir, action, this.supportPayload())
        else start(this.denialWorkspace || globalThis.$workspace, this.denialDataDir || globalThis.$dataDir || $falcon.$dataDir, action)
        this.busy = true
        this.watchWorker()
      } catch (error) {
        if (mode === 'support') this.finishSupport(1, String(error.message || error))
        else if (mode.startsWith('assist-')) this.finishAssist(1, String(error.message || error))
        else this.message = String(error.message || error)
      }
    },
    watchWorker() {
      if (this.timer === null && this.busy) this.timer = setInterval(() => this.update(), 250)
    },
    pollInstaller() {
      let result = ''
      try { result = launcherResult().trim() } catch (_) { /* Retry until the deadline. */ }
      if (!result && Date.now() < this.applyDeadline) return
      clearInterval(this.timer)
      this.timer = null
      this.busy = false
      this.operation = ''
      this.applyDeadline = 0
      if (result === 'installed') {
        this.launcherUpdate = ''
        this.message = '启动器安装成功，如未自动打开请重新进入'
      } else {
        this.message = result || '尚未收到安装结果，请重新打开启动器确认版本'
      }
    },
    update() {
      if (this.operation === 'applying') { this.pollInstaller(); return }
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
      if (this.operation === 'support') { this.finishSupport(code, line); return }
      if (this.operation.startsWith('assist-')) { this.finishAssist(code, line); return }
      if (this.operation === 'check') {
        this.frameworkUpdate = ''
        this.launcherUpdate = ''
        if (!code) {
          try {
            const updates = JSON.parse(detailsResult())
            this.frameworkUpdate = this.installed && updates.framework || ''
            this.launcherUpdate = updates.launcher || ''
            this.message = [this.launcherFailure, updates.message || line].filter(Boolean).join(' · ')
          } catch (_) { this.message = '更新信息读取失败，请重试' }
          return
        }
      }
      if (code !== 0) {
        this.message = this.stopping ? '已停止，可以重试' : code === 75 ? '有另一项任务正在进行' :
          /^DENIAL_SESSION_RESTORED\b/.test(line) ? '系统桌面已恢复，可通过远程协助排查退出原因' : line || '操作失败（' + code + '）'
        if (this.operation === 'check' && this.launcherFailure) this.message = this.launcherFailure
        if (this.operation === 'history' && !this.stopping) this.message = '在线日志暂不可用，可查看内置记录'
        return
      }
      if (this.operation === 'history' || this.operation === 'storage') {
        try {
          const details = JSON.parse(detailsResult())
          if (this.operation === 'history') {
            const entries = Array.isArray(details.changelog) ? details.changelog : []
            this.notes = entries.length ? entries : fallbackNotes
            this.noteIndex = Math.min(this.noteIndex, this.notes.length - 1)
            this.message = entries.length ? '已读取最近同步的版本记录' : '内置版本记录 · 联网后可刷新'
          } else { this.space = details; this.message = '' }
        } catch (_) { this.message = '读取失败，请重试' }
        return
      }
      if (this.operation === 'launcher') {
        this.launcherFailure = ''
        if (line === 'DENIAL_LAUNCHER_PENDING') {
          this.operation = 'applying'
          this.busy = true
          this.stopping = false
          this.applyDeadline = Date.now() + 90000
          this.message = '启动器已校验，等待系统安装结果'
          this.watchWorker()
        } else {
          this.launcherUpdate = ''
          this.message = line
        }
        return
      }
      if (this.operation === 'uninstall' || this.operation === 'purge') {
        this.notice = line
        this.view = 'home'
        this.run('status')
        return
      }
      if (this.operation === 'status') {
        try {
          const device = JSON.parse(statusResult())
          if (device.version !== this.version || device.state !== this.state) this.frameworkUpdate = ''
          this.state = device.state
          this.version = device.version || ''
          this.assistActive = device.assist === 'active'
          this.launcherVersion = device.launcher || ''
          this.launcherFailure = device.launcherFailure || ''
          this.message = this.notice || this.launcherFailure
          this.notice = ''
          const open = this.openOnReady && this.installed
          this.openOnReady = false
          if (open) this.run('desktop')
          else if (!this.checked) {
            this.checked = true
            this.run('check')
          }
        } catch (_) { this.message = '状态读取失败，请重试' }
      } else {
        if (this.operation === 'update') {
          this.frameworkUpdate = ''
          this.notice = line
        }
        this.run('status')
      }
    },
    stop() {
      if (!this.busy || this.stopping || this.operation === 'applying') return
      this.stopping = true
      this.message = '正在停止'
      cancel()
    },
    suspend(unload) {
      this.hidden = true
      this.stopPaymentTimer()
      if (unload) this.closeEditor()
      if (!unload && this.operation === 'support') {
        clearInterval(this.timer)
        this.timer = null
        return
      }
      this.stopAssistTimer()
      if (this.queued === 'assist-close') return
      if (this.operation === 'assist-close' || this.operation === 'assist-allow') {
        clearInterval(this.timer)
        this.timer = null
        return
      }
      this.queued = ''
      clearInterval(this.timer)
      this.timer = null
      if (unload || this.operation !== 'desktop') this.stop()
    },
    resume() {
      this.hidden = false
      this.watchPayment()
      if (this.view === 'assist' && !this.busy) this.run('assist-poll')
      this.watchWorker()
    }
  }
}
