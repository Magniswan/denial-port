# Orange 蓝牙音频接入

桌面 0.1.46 在基础 `program` 分包内安装 PipeWire、WirePlumber、蓝牙 SPA 插件及其私有依赖。现有 Denial 音量和音频输出界面继续通过 PulseAudio 协议连接 `pipewire-pulse`，音乐的蓝牙输出由 PipeWire 直接管理。原厂 BlueZ 和配对资料仍保留，不替换固件系统库。

`run-denial.sh` 启动会话时记录蓝牙开关及已连接设备，暂时关闭适配器并暂停经过进程身份核验的原厂 BlueALSA 监督进程。PipeWire 就绪后恢复原来的开关状态，重连之前的设备；输出监听器把耳机选为默认设备并迁移原输出上的播放流。手动选择其他输出后，沿用现有的路由策略，直到耳机重新连接。

正常退出先停止播放工作进程及 PipeWire，再恢复原厂 BlueALSA 和适配器状态。`display-session` 的独立恢复进程也会读取同一份交接记录，在会话异常退出后执行恢复。恢复失败时保留记录供再次尝试。

## 2026-12-10：现场杂音与 AAC 协商兼容处理

在用户报告“有音乐同时滋滋响”的原连接中，实际输出为 AAC 44.1 kHz，播放器输出为 48 kHz。抓取的 AAC 传输配置只有一个采样率位；主机 RTP 发包连续，发送音频解码后与编码前 monitor 波形相关系数约 0.988。切换编码再切回 AAC 后，新连接为 48 kHz，同一播放器仍在播放，用户确认“没有滋滋声了”。切换也重建了传输，因此这证明重新协商有效，尚不能单独证明 44.1 kHz 本身是唯一根因，也不等于早前的随机短颤全部消失。

`tools/patch-pipewire-aac.py` 对校验过的 PipeWire 0.3.65 源码施加可选协商策略。Orange 的私有运行库默认设置 `DENIAL_BLUETOOTH_AAC_RATE=48000`，同时限制 AAC 的端点能力、本地主动选取配置和对端发起连接时的配置校验，避免重连再次接受 44.1 kHz。其他机型默认保留上游行为；显式设置 `0` 可恢复全部采样率，`44100` 可用于对照。SBC / LDAC 保留原来的能力，不替换固件音频库。构建脚本会保留补丁源码。

缺失 A2DP 的恢复先等待五秒正常协商；重连后仅将仍停在通话配置的设备切回音乐模式，保留正在切换的 A2DP 编码和显式关闭的配置，并再次检查录音流，避免与正常协商争抢。

`tools/test-aac-rate-policy.c` 通过新 ARM64 插件导出的实际 codec ABI 检查能力声明、选取配置、对端配置拒绝、48 kHz FDK 编码器初始化及取消限制。运行时在词典笔上使用私有库加载器执行，不依赖模拟的采样率判断。

## 构建与安装

`tools/build-amr.ps1` 纳入全部会话脚本；`tools/package-online.py` 调用 `tools/prepare-bluetooth-audio.py` 构建随包运行库。后者逐个校验 `tools/bluetooth-packages.tsv` 和 AAC 源码的 SHA-256，写入来源及许可。最终程序包的校验清单覆盖这些文件，安装、升级和修复都使用既有安装器流程，不依赖设备上残留的测试目录。

蓝牙相关回归检查：

```sh
bash tools/test-bluetooth-session.sh
bash tools/test-bluetooth-output.sh
python3 tools/test-diagnostic-runtime.py
python3 tools/test-online-install.py dist/online-0.1.46 --app-center
python3 tools/test-online-install.py dist/online-0.1.45 dist/online-0.1.46
```

在线安装测试检查新装或升级后的 ARM64 PipeWire / WirePlumber 能在 QEMU 中执行，AAC / LDAC 插件存在，离线修复能恢复受损的 AAC 插件，既有应用及用户设置保持可用。QEMU 不验证蓝牙射频和可闻音质。

## 真机记录：2026-12-09

RK3562 Orange V10、Linux 5.10.160，FreeBuds 7：设备候选会话已建立 AAC / A2DP 输出并自动选为默认设备；90 秒本地音乐播放进程正常完成，PipeWire core / pulse 日志无报错。退出后原厂 BlueALSA 及已连接耳机恢复，再次进入桌面后 AAC 输出和默认路由恢复。

该记录不代表用户已确认短促颤音消失。LDAC、耳机按键、通话及长时间连续播放仍需分别验收。0.1.46 安装包与设备安装结果应以本次生成的清单及运行进程为准；本地生成不等于线上发布。

## 2026-12-10：部分连接恢复与原厂空闲策略交接

Orange 原厂 `input-event-daemon` 有独立于 Denial 的空闲策略：570 秒调暗、600 秒关闭背光并将 CPU / DDR 固定到低频、1200 秒执行 `system_sleep_wakeup`。后者会先关闭蓝牙和 Wi-Fi。音乐应用的后台播放不会被这套策略识别。

`display-session` 在交接显示时按可执行文件和进程启动时间识别、暂停原厂空闲守护进程，保留 Denial 的电源键和 KMS 息屏。独立恢复进程在正常退出或会话异常后，先让原厂守护进程重新加载原来的配置并重置空闲计时，再继续运行；不改原厂配置或休眠脚本。`tools/test-firmware-idle.cpp` 在真机的私有挂载命名空间中运行加速的三秒策略，检查暂停、恢复及恢复后的重新计时。

蓝牙恢复监听器现在区分设备连接、音频输出存在和 A2DP 输出可用。设备仅连上 HFP / AVRCP，或者 A2DP 部分断开后留下 mSBC / CVSD 通话输出时，在没有录音流的情况下重连 A2DP，并恢复该设备当前可用的最高优先级音乐编码。已有 A2DP 输出和用户手动选择的其他输出保持原来的行为；麦克风正在使用时保留 HFP。每次连接最多尝试三次，间隔至少五秒。无关的 PulseAudio 客户端事件不能无限延长重试的等待时间。

另修复 UPower 启动时继承 Falcon 的启动锁、DRM 和输入描述符的问题。这些描述符可能在原 miniapp 退出后继续阻止下次进入桌面。

回归命令：

```sh
bash tools/test-pipewire-bluetooth.sh
bash tools/test-bluetooth-output.sh
bash tools/test-bluetooth-session.sh
```

真机检查使用 `tools/inspect-session-audio.sh` 进入实际运行会话的音频环境，`tools/stress-bluetooth-device.sh` 验证完整重连和只断开 A2DP 后的自动恢复。`tools/probe-yetease-audio.rs` 链接实际构建的 `ncm_player`，走 Symphonia、f32 环形缓冲、CPAL 和 ALSA Pulse 插件；它用于播放器链路验证，不替代应用 UI 和可闻音质验收。`tools/summarize-bluetooth-audio.py` 只统计本地 btmon 记录的 RTP 发送间隔，不把发送正常写成射频接收或耳机音质已确认。

排查时另发现原厂 `paplay` 对部分 24 位 FLAC 文件输出电流声；同一语音的 16 / 24 位 WAV 正常。不要用该系统测试播放器的 FLAC 结果判断蓝牙编码质量，也不要把这个测试工具的问题与用户描述的短促随机颤动混为一谈。用户现场确认过一段正确解码的 AAC 音乐无颤动；随机问题仍需要多轮重连和持续播放证据。

PipeWire 0.3.65 的 `pw-top` ERR 同时包含实际 xrun 和 profiler 采样时未完成的节点状态。需要分别读取 profiler info 的 `xrun_count` 与 driver status，不能把 ERR 全部视作真实欠载。此次缓冲对照未作为生产修复固化；仍沿用原来的音频时钟设置。

本地修复补丁已安装到此次连接的 Orange。最终 12 轮完整重连 / A2DP 部分断开测试全部恢复 AAC 和默认耳机输出；屏幕关闭超过 22 分钟，期间音乐引擎连续循环播放 1103 秒，Wi-Fi / 蓝牙射频保持开启。约 5.17 万个 RTP 发包没有序号缺口或超过 100 ms 的发送间隔。唤醒后 DRM 输出为 On、触摸驱动 `tp_suspend=0`，随后恢复息屏并停止测试音频。安装清单完整校验通过，音量保留 15%。当前附近没有可用的已保存 Wi-Fi 热点，因此只验证射频和接口未被关闭，未验证联网播放；随机短颤本轮未复现，不能据此保证所有情况下均已根除。
