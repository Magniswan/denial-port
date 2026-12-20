# RK3562 MELON V10

X6 Pro（YDPX6-2）实机只读采集，2026-12-12。不含序列号、MAC 等设备标识。

| 项 | 值 |
| --- | --- |
| compatible | `rockchip,rk3562-melon-v10`（另有 `rockchip,rk3562`） |
| 架构 / 内核 | aarch64 / Linux 5.10.160 |
| 用户态 | glibc 2.36 |
| GPU | Mali-G52，`/dev/mali0`，GLES 3.2，renderer=Mali-G52 |
| 面板 | DSI 480×960 扫描，可见区 266×960；正确横向输出 90°（270° 上下颠倒） |
| 触控 | `fts_ts`（`/dev/input/by-path/platform-ffa00000.i2c-event`） |
| 按键 | Home、VolumeUp=115、VolumeDown=114 同在 `adc-keys`（`platform-adc-keys-event`） |
| 电源键 | `platform-ff200000.i2c-platform-rk805-pwrkey-event`（rk805 pwrkey） |
| Wi-Fi | bes2600 |
| 音频 | rk817 / aw883xx；原厂 `bluealsa --profile=a2dp-source` 由 `guardian_run/runBlueAlsa` 守护 |
| 传感器 / 触控挂起节点 | 无 `/sys/kernel/gsensor`、无 `/sys/kernel/touchscreen` |
| UPower | 未验证（固件无 upowerd） |

## 配置

`catalog/profiles/rk3562-melon-v10.json` 使用 `gpu: orange`（复用 Orange 的 Mali 驱动分包与 AOT 校验）。
`catalog/prepare-melon.sh` 放行 melon 的 compatible，并在首次安装时写入
`DENIAL_PANEL_ORIENTATION=90`。`home` 为 `adc-keys`，`power` 为 melon 的 by-path 全名。

## 真机结果（旧分包结构自建发布）

- 进入/退出桌面、Home 恢复原厂界面：通过
- 显示：weston 持有 DRM master，监督器交接时先结束 weston、退出时按原参数拉起
- 触控：固件 `cfg.json` 的 tp 路径与 melon 不符，按设备名回退查找；标定注入后边缘可点
- 音量键：监督器在 adc-keys 上处理，先改桌面 PipeWire 音量，退出时同步固件音量
- Wi-Fi：跳过 `p2p-dev-*` 接口，扫描与连接正常
- GPU：renderer=Mali-G52，GLES 3.2
- FluffyChat：从会话内启动时中文正常；从 SSH 等会话 mount namespace 外启动时缺字体（无文字）
- 蓝牙耳机：待复测。旧结构下 PipeWire 只剩 HFP，原厂 bluealsa 的 guardian_run 是
  busybox 脚本（exe=/usr/bin/busybox），旧判断未暂停它，已改为按 cmdline 判断
- 幽灵点击：来自 `/userdisk/ssh/screen-keepalive.sh` 每 20 秒调用 `hal-screen keep`
  （该命令会注入一次触摸），已禁用；Denial 自身不调用

## 待验证

- 用新分包结构（compositor / device-session / shell-aot 等拆分）构建并复测
- 蓝牙耳机出声（A2DP）与 FluffyChat 在桌面启动时的文字
- upower / systemPower / sessionAuth / ondemand 当前均为关闭，未在 melon 验收

## 已知问题（本次未在 port 层修复）

- **PiliPlus 播放页时间与分段文字不显示**：`_VideoTime` 用 `fontFamily: Monospace`
  直接画 Paragraph，而该字族未在 PiliPlus 的 FontManifest 注册；属上游 PiliPlus /
  Flutter 字体问题，不在本仓库改动范围，用户确认由上游处理。
- **全屏应用里的底部手势条与返回**：壳在应用全屏时主动收起 pill
  （denialwm/denial #418、#419），第一次底部上滑只唤出 pill，再滑动才回桌面；
  左/右边缘返回手势仍可用（会向聚焦窗口发 KEY_BACK）。可在 `run-denial.sh` 设
  `DENIAL_MOBILE_DEFAULT_FULLSCREEN=0` 让新开应用不全屏（代价是应用区少 48px 状态栏），
  该开关未在新分包结构上复测。
- **FluffyChat 无文字**：仅当从 SSH 等会话 mount namespace 之外启动时缺字体
  （session-fonts.sh 的 /usr/share/fonts 绑定只在会话内）；从桌面启动正常。
- **蓝牙耳机 A2DP**：修复了原厂 `guardian_run` 是 busybox 脚本导致的识别失败，
  待在新分包结构上复测出声。
- **幽灵点击**：来自 `/userdisk/ssh/screen-keepalive.sh` 的 `hal-screen keep`
  （每次调用注入一次触摸，每 20 秒一次），已禁用该脚本；不是 Denial 自身行为。
- **`tools/test-pen-volume.sh` 依赖本机 `build/libydhal_devices.so`** 的 SHA-256，
  没有该文件的构建环境会在最后一步失败（测试环境依赖，非脚本回归）。
