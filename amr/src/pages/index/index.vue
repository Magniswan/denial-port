<template>
  <div :class="compact ? 'page portrait' : 'page'">
    <div class="content">
      <text class="title">Denial 桌面</text>
      <text v-if="summary" class="summary">{{ summary }}</text>
      <text v-if="message" class="message">{{ message }}{{ percent === null ? '' : ' · ' + percent + '%' }}</text>
      <div v-if="busy && percent !== null" class="track"><div class="fill" :style="{ width: percent + '%' }"></div></div>
    </div>
    <div :class="compact ? 'actions column' : 'actions'">
      <div v-if="!busy || operation === 'check'" class="button primary" @click="run(primaryMode)"><text class="primary-text">{{ primaryLabel }}</text></div>
      <div v-if="(!busy || operation === 'check') && installed" class="button secondary" @click="run('repair')"><text class="secondary-text">修复框架</text></div>
      <div v-if="!busy || operation === 'check'" class="button secondary" @click="run('report')"><text class="secondary-text">上报设备诊断</text></div>
      <div v-if="busy && transfer" class="button secondary" @click="stop"><text class="secondary-text">{{ stopping ? '正在停止' : '停止' }}</text></div>
    </div>
  </div>
</template>

<script>
import manager from './manager.js'
export default manager
</script>

<style scoped>
.page { flex: 1; justify-content: center; padding: 16px 28px; background-color: #142522; }
.portrait { padding: 20px; }
.content { margin-bottom: 10px; }
.title { color: #f2faf6; font-size: 28px; lines: 1; }
.summary { margin-top: 3px; color: #b4cdc4; font-size: 16px; lines: 1; }
.message { margin-top: 5px; color: #e5f1ec; font-size: 15px; lines: 2; text-overflow: ellipsis; }
.actions { flex-direction: row; align-items: flex-start; }
.column { flex-direction: column; }
.button { min-width: 105px; height: 42px; padding: 0px 14px; margin-right: 8px; margin-top: 4px; align-items: center; justify-content: center; border-radius: 8px; }
.primary { background-color: #b1e8ce; }
.primary-text { color: #102f24; font-size: 18px; }
.secondary { background-color: #30463e; }
.secondary-text { color: #edf7f0; font-size: 17px; }
.track { height: 4px; margin-top: 7px; background-color: #354a41; }
.fill { height: 4px; background-color: #b1e8ce; }
</style>
