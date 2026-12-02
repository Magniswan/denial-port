<template>
  <div class="page">
    <text class="title">Denial</text>
    <text class="status">{{ status }}</text>
    <div class="actions">
      <text class="button" @click="run('probe')">检查环境</text>
      <text class="button" @click="run('desktop')">试运行桌面</text>
      <text v-if="busy" class="button" @click="stop">停止</text>
    </div>
  </div>
</template>

<script>
import { start, poll, cancel, log } from 'denial_port'

export default {
  data() {
    return { status: 'RK3562 测试版 · 桌面试运行 25 秒', busy: false, timer: null }
  },
  beforeDestroy() {
    this.stop()
    clearInterval(this.timer)
  },
  methods: {
    run(mode) {
      if (this.busy) return
      try {
        const workspace = this.denialWorkspace || globalThis.$workspace
        const data = this.denialDataDir || globalThis.$dataDir || $falcon.$dataDir
        start(workspace, data, mode)
        this.busy = true
        this.status = mode === 'probe' ? '正在检查运行环境，首次需要解包' : '正在检查显示权限并启动桌面'
        this.timer = setInterval(() => this.update(), 500)
      } catch (error) {
        this.status = String(error.message || error)
      }
    },
    update() {
      const code = poll()
      if (code < 0) return
      clearInterval(this.timer)
      this.timer = null
      this.busy = false
      this.status = code === 0 ? (log() || '运行完成') : (log() || '运行失败（' + code + '）')
    },
    stop() {
      if (!this.busy) return
      cancel()
      this.status = '正在停止'
    }
  }
}
</script>

<style>
.page { flex: 1; padding: 16px 24px; background-color: #121620; }
.title { color: #ffffff; font-size: 28px; }
.status { color: #d1d9ea; font-size: 19px; margin-top: 8px; lines: 2; }
.actions { flex-direction: row; margin-top: 12px; }
.button { color: #172034; background-color: #d6e3ff; border-radius: 14px; padding: 8px 16px; margin-right: 12px; font-size: 19px; }
</style>
