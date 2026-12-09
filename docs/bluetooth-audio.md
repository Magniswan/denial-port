# Orange 蓝牙音频接入

桌面 0.1.46 在基础 `program` 分包内安装 PipeWire、WirePlumber、蓝牙 SPA 插件及其私有依赖。现有 Denial 音量和音频输出界面继续通过 PulseAudio 协议连接 `pipewire-pulse`，音乐的蓝牙输出由 PipeWire 直接管理。原厂 BlueZ 和配对资料仍保留，不替换固件系统库。

`run-denial.sh` 启动会话时记录蓝牙开关及已连接设备，暂时关闭适配器并暂停经过进程身份核验的原厂 BlueALSA 监督进程。PipeWire 就绪后恢复原来的开关状态，重连之前的设备；输出监听器把耳机选为默认设备并迁移原输出上的播放流。手动选择其他输出后，沿用现有的路由策略，直到耳机重新连接。

正常退出先停止播放工作进程及 PipeWire，再恢复原厂 BlueALSA 和适配器状态。`display-session` 的独立恢复进程也会读取同一份交接记录，在会话异常退出后执行恢复。恢复失败时保留记录供再次尝试。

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
