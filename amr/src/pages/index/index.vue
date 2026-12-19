<template>
  <div :class="compact ? 'page portrait' : 'page'">
    <div v-if="view === 'home'" class="home">
    <div class="content">
      <div class="brand">
        <div class="accent"></div>
        <text class="title">Denial 桌面</text>
        <text v-if="launcherVersion" class="version">v{{ launcherVersion }}</text>
      </div>
      <text v-if="summary" class="summary">{{ summary }}</text>
      <text v-if="message" class="message">{{ message }}{{ percent === null ? '' : ' · ' + percent + '%' }}</text>
      <div v-if="busy && percent !== null" class="track"><div class="fill" :style="{ width: percent + '%' }"></div></div>
    </div>
    <div :class="compact ? 'actions column' : 'actions'">
      <div v-if="!busy || operation === 'check'" class="button primary" @click="run(primaryMode)"><text class="primary-text">{{ primaryLabel }}</text></div>
      <div v-if="available && (frameworkUpdate || launcherUpdate)" class="actions">
        <div v-if="frameworkUpdate" class="button support" @click="updateFramework"><text class="secondary-text">更新框架</text></div>
        <div v-if="launcherUpdate" class="button support" @click="run('launcher')"><text class="secondary-text">更新启动器</text></div>
      </div>
      <div v-if="available" class="button support" @click="enterAssist"><text class="secondary-text">{{ assistActive ? '协助中' : '远程协助' }}</text></div>
      <div v-if="available" class="button secondary" @click="show('more')"><text class="secondary-text">更多</text></div>
      <div v-if="busy && transfer" class="button secondary" @click="stop"><text class="secondary-text">{{ stopping ? '正在停止' : '停止' }}</text></div>
    </div>
    </div>
    <div v-else-if="view === 'feedback'">
      <div class="brand">
        <div class="accent"></div>
        <text class="detail-title">意见反馈</text>
        <text class="version">{{ supportHint || (sent ? '已提交' : feedbackText.length + ' / 1000') }}</text>
      </div>
      <div v-if="!sent">
        <div class="entry" @click="editField('feedbackText')">
          <text :class="feedbackText ? 'entry-text' : 'entry-hint'">{{ feedbackText || '点此填写遇到的问题或建议' }}</text>
        </div>
        <div :class="compact ? 'column' : 'actions'">
          <div class="button secondary" @click="leaveSupport"><text class="secondary-text">返回</text></div>
          <div class="button support" @click="editField('contact')"><text class="secondary-text">{{ contact ? contact.slice(0, 16) : '联系方式（选填）' }}</text></div>
          <div class="button primary" @click="sendSupport('feedback')"><text class="primary-text">{{ available ? '提交反馈' : '提交中…' }}</text></div>
        </div>
      </div>
      <div v-else>
        <text class="thanks">谢谢，已收到你的反馈 · #{{ sent }}</text>
        <div class="actions"><div class="button primary" @click="leaveSupport"><text class="primary-text">完成</text></div></div>
      </div>
    </div>
    <div v-else-if="view === 'donate' && !payment">
      <div class="brand">
        <div class="accent"></div>
        <text class="detail-title">捐赠支持</text>
        <text class="version">{{ supportHint || '完全自愿，不影响使用' }}</text>
      </div>
      <div class="actions">
        <div :class="amount === '1' ? 'choice chosen' : 'choice'" @click="pickAmount('1')"><text class="secondary-text">¥1</text></div>
        <div :class="amount === '5' ? 'choice chosen' : 'choice'" @click="pickAmount('5')"><text class="secondary-text">¥5</text></div>
        <div :class="amount === '10' ? 'choice chosen' : 'choice'" @click="pickAmount('10')"><text class="secondary-text">¥10</text></div>
        <div :class="amount === '1' || amount === '5' || amount === '10' ? 'choice' : 'choice chosen'" @click="editField('amount')"><text class="secondary-text">自定义</text></div>
      </div>
      <div :class="compact ? 'column' : 'actions'">
        <div class="button secondary" @click="leaveSupport"><text class="secondary-text">返回</text></div>
        <div :class="method === 'wxpay' ? 'button chosen' : 'button secondary'" @click="pickMethod('wxpay')"><text class="secondary-text">{{ method === 'wxpay' ? '✓ 微信' : '微信' }}</text></div>
        <div :class="method === 'alipay' ? 'button chosen' : 'button secondary'" @click="pickMethod('alipay')"><text class="secondary-text">{{ method === 'alipay' ? '✓ 支付宝' : '支付宝' }}</text></div>
        <div class="button primary" @click="sendSupport('donate')"><text class="primary-text">{{ available ? '生成付款码  ¥' + amount : '生成中…' }}</text></div>
      </div>
    </div>
    <div v-else-if="view === 'donate' && payment" :class="compact ? 'scan column' : 'scan'">
      <image v-if="!payment.paid" :key="payment.id" class="qr" :src="payment.qr" resize="contain" />
      <div class="scan-copy">
        <text class="detail-title">{{ payment.paid ? '捐赠成功' : method === 'wxpay' ? '微信扫码' : '支付宝扫码' }} · ¥{{ amount }}</text>
        <text class="assist-body">{{ supportHint }}</text>
        <div class="actions">
          <div class="button secondary" @click="leaveSupport"><text class="secondary-text">{{ payment.paid ? '完成' : '返回' }}</text></div>
          <div v-if="!payment.paid" class="button support" @click="sendSupport('status')"><text class="secondary-text">{{ busy ? '查询中' : '查询到账' }}</text></div>
        </div>
      </div>
    </div>
    <div v-else-if="view === 'assist'" class="details">
      <div class="brand">
        <div :class="assist.state === 'closed' || assistError ? 'warning' : 'accent'"></div>
        <text class="detail-title">{{ assistTitle }}</text>
        <text v-if="assist.code && !assistError && seconds > 0" class="digits">{{ assist.code }}</text>
      </div>
      <scroller scroll-direction="vertical" :style="{ width: detailWidth + 'px', height: detailHeight + 'px' }">
        <text class="assist-body">{{ assistText }}</text>
      </scroller>
      <div :class="compact ? 'actions column' : 'actions'">
        <div v-if="!ending" class="button secondary" @click="endAssist"><text class="secondary-text">{{ assistBackOnly ? '返回' : assist.state === 'pending' && !assist.shell ? '拒绝并撤销' : assist.state === 'revoking' ? '重试撤销' : '撤销授权' }}</text></div>
        <div v-if="!busy && assistBackOnly && assistError" class="button secondary" @click="revokeAssist"><text class="secondary-text">撤销授权</text></div>
        <div v-if="!busy && (assist.state === 'waiting' || assist.state === 'ready' || assist.state === 'paused')" class="button support" @click="leaveAssist"><text class="secondary-text">保留授权并返回</text></div>
        <div v-if="!busy && assist.state === 'revoking'" class="button secondary" @click="leaveRevocation"><text class="secondary-text">稍后重试</text></div>
        <div v-if="!busy && assistError" class="button primary" @click="run('assist-poll')"><text class="primary-text">重试</text></div>
        <div v-if="!busy && !assistError && assist.state === 'closed'" class="button support" @click="nextDuration"><text class="secondary-text">授权 {{ durationLabel }} ›</text></div>
        <div v-if="!busy && !assistError && assist.state === 'closed'" class="button primary" @click="run('assist-open')"><text class="primary-text">同意远程控制并生成配对码</text></div>
        <div v-if="!busy && !assistError && !assist.shell && assist.state === 'pending' && seconds > 0" class="button primary" @click="allowAssist"><text class="primary-text">允许本次读取</text></div>
      </div>
    </div>
    <div v-else class="details">
      <text class="detail-title">{{ heading }}</text>
      <scroller scroll-direction="vertical" :style="{ width: detailWidth + 'px', height: detailHeight + 'px' }">
        <div v-if="view === 'more'">
          <text class="summary">启动器 {{ launcherVersion }}{{ version ? ' · 框架 ' + version : '' }}</text>
          <div :class="compact ? 'actions column' : 'actions'">
            <div v-if="available && installed" class="button secondary" @click="updateFramework"><text class="secondary-text">更新框架</text></div>
            <div v-if="available" class="button secondary" @click="run('launcher')"><text class="secondary-text">更新启动器</text></div>
            <div v-if="available" class="button secondary" @click="show('history')"><text class="secondary-text">更新日志</text></div>
            <div v-if="available" class="button secondary" @click="show('feedback')"><text class="secondary-text">意见反馈</text></div>
            <div v-if="available" class="button support" @click="show('donate')"><text class="secondary-text">捐赠支持</text></div>
          </div>
          <div v-if="available" class="rotation">
            <text class="summary">屏幕方向（退出桌面后重新进入生效）</text>
            <div :class="compact ? 'actions column' : 'actions'">
              <div class="button secondary" @click="setRotation('90')"><text class="secondary-text">{{ rotation === '90' ? '✓ ' : '' }}横屏 90°</text></div>
              <div class="button secondary" @click="setRotation('270')"><text class="secondary-text">{{ rotation === '270' ? '✓ ' : '' }}横屏 270°</text></div>
              <div class="button secondary" @click="setRotation('portrait')"><text class="secondary-text">{{ rotation === 'portrait' ? '✓ ' : '' }}竖屏</text></div>
              <div class="button secondary" @click="setRotation('firmware')"><text class="secondary-text">{{ rotation === 'firmware' ? '✓ ' : '' }}跟随固件</text></div>
            </div>
          </div>
          <div :class="compact ? 'actions column' : 'actions'">
            <div v-if="available && installed" class="button secondary" @click="repair"><text class="secondary-text">修复框架</text></div>
            <div v-if="available" class="button secondary" @click="show('storage')"><text class="secondary-text">空间占用</text></div>
            <div v-if="available" class="button secondary" @click="show('uninstall')"><text class="secondary-text">卸载 Denial</text></div>
          </div>
        </div>
        <div v-if="view === 'history' && note">
          <text class="summary">{{ note.component === 'launcher' ? '启动器' : '框架' }} {{ note.version }} · {{ noteIndex + 1 }}/{{ notes.length }}</text>
          <text class="note-title">{{ note.title }}</text>
          <text class="body">{{ note.text }}</text>
        </div>
        <div v-if="view === 'storage' || view === 'uninstall'">
          <text v-if="space" class="body">{{ spaceSummary }}</text>
          <text v-if="space" class="body">保留内容约 {{ size(space.retained) }} · 磁盘可用 {{ size(space.available) }}</text>
          <text class="hint">更新成功后自动清理旧框架。当前框架与修复缓存共用的文件只计一次。外部个人目录不计入。</text>
          <text v-if="view === 'uninstall'" class="body">卸载桌面、应用和安装缓存。默认保留个人数据；启动器仍可用于重新安装。</text>
        </div>
        <div v-if="view === 'confirm'">
          <text class="body">{{ clearData ? '将卸载 Denial，并永久删除安装目录内的个人文件、账号和设置。' : '将卸载 Denial 桌面及应用，保留个人文件、账号和设置。' }}</text>
          <text class="hint">{{ clearData ? '清除后无法恢复，请确认已有备份。外部目录不会清除。' : spaceSummary }}</text>
        </div>
        <text v-if="message" class="body">{{ message }}{{ percent === null ? '' : ' · ' + percent + '%' }}</text>
      </scroller>
      <div :class="compact ? 'actions column' : 'actions'">
        <div v-if="available || operation === 'history' || operation === 'storage'" class="button secondary" @click="back"><text class="secondary-text">{{ view === 'confirm' ? '取消' : '返回' }}</text></div>
        <div v-if="view === 'history' && noteIndex > 0" class="button secondary" @click="noteIndex--"><text class="secondary-text">上一条</text></div>
        <div v-if="view === 'history' && noteIndex + 1 < notes.length" class="button secondary" @click="noteIndex++"><text class="secondary-text">下一条</text></div>
        <div v-if="view === 'history' && !busy" class="button secondary" @click="run('history')"><text class="secondary-text">刷新</text></div>
        <div v-if="view === 'storage' && !busy" class="button secondary" @click="run('storage')"><text class="secondary-text">重新统计</text></div>
        <div v-if="view === 'uninstall' && space && !busy" class="button secondary" @click="requestUninstall(false)"><text class="secondary-text">保留数据卸载</text></div>
        <div v-if="view === 'uninstall' && space && !busy" class="button danger" @click="requestUninstall(true)"><text class="secondary-text">清除数据并卸载</text></div>
        <div v-if="view === 'confirm' && !busy" class="button danger" @click="confirmUninstall"><text class="secondary-text">确认卸载</text></div>
        <div v-if="busy && transfer" class="button secondary" @click="stop"><text class="secondary-text">{{ stopping ? '正在停止' : '停止' }}</text></div>
      </div>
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
.home { justify-content: center; }
.content { margin-bottom: 10px; }
.brand { flex-direction: row; align-items: center; }
.accent { width: 5px; height: 22px; margin-right: 10px; border-radius: 3px; background-color: #8ce7c1; }
.warning { width: 5px; height: 22px; margin-right: 10px; border-radius: 3px; background-color: #ffbf83; }
.version { margin-left: 12px; font-size: 14px; color: #abc8bc; }
.digits { margin-left: 22px; font-size: 32px; color: #aff3d4; }
.explain { color: #dcebe6; font-size: 16px; margin-top: 6px; margin-bottom: 10px; lines: 5; }
.assist-body { color: #dcebe6; font-size: 16px; margin-top: 6px; margin-bottom: 10px; }
.support { background-color: #225d53; }
.title { color: #f2faf6; font-size: 28px; lines: 1; }
.summary { margin-top: 3px; color: #b4cdc4; font-size: 16px; lines: 1; }
.message { margin-top: 5px; color: #e5f1ec; font-size: 15px; lines: 2; text-overflow: ellipsis; }
.rotation { flex-direction: column; align-items: flex-start; }
.actions { flex-direction: row; align-items: flex-start; }
.entry { padding: 9px 14px; height: 64px; border-radius: 10px; background-color: #243c35; margin-top: 4px; margin-bottom: 5px; justify-content: center; }
.entry-text { color: #f2faf6; font-size: 17px; lines: 2; text-overflow: ellipsis; }
.entry-hint { color: #aac6bc; font-size: 17px; }
.thanks { color: #b1e8ce; font-size: 20px; margin-top: 12px; margin-bottom: 12px; }
.choice { min-width: 58px; margin-right: 8px; margin-top: 6px; margin-bottom: 6px; height: 44px; padding: 0px 12px; border-radius: 8px; align-items: center; justify-content: center; background-color: #30463e; }
.scan { flex-direction: row; align-items: center; justify-content: center; }
.qr { width: 156px; height: 156px; }
.scan-copy { margin-left: 18px; margin-top: 6px; align-items: flex-start; }
.column { flex-direction: column; }
.button { min-width: 105px; height: 42px; padding: 0px 14px; margin-right: 8px; margin-top: 4px; align-items: center; justify-content: center; border-radius: 8px; }
.primary { background-color: #b1e8ce; }
.primary-text { color: #102f24; font-size: 18px; }
.secondary { background-color: #30463e; }
.secondary-text { color: #edf7f0; font-size: 17px; }
.chosen { background-color: #17675b; border-color: #8ce7c1; border-width: 2px; }
.danger { background-color: #77413e; }
.detail-title { color: #f2faf6; font-size: 22px; lines: 1; margin-bottom: 4px; }
.note-title { color: #edf7f0; font-size: 17px; margin-top: 4px; }
.body { color: #e5f1ec; font-size: 16px; margin-top: 5px; lines: 24; }
.hint { color: #b4cdc4; font-size: 14px; margin-top: 5px; lines: 12; }
.track { height: 4px; margin-top: 7px; background-color: #354a41; }
.fill { height: 4px; background-color: #b1e8ce; }
</style>
