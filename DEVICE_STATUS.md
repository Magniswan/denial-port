# 设备适配进度

新增板型或固件请先看[适配规范](docs/device-porting.md)，复制[验收记录模板](docs/device-record.md)。在下表登记板型、固件、profile 或待识别状态，链接记录，分开写仓库配置、线上版本和真机结论。下方历史结果仅对应记录当时的版本。

截至 2026-12-09，设备目录收录一个板型。版本取自仓库内的发布配置。表中每项实测只适用于写明的固件、功能和版本。 [设备配置](catalog/profiles/) · [启动器版本](amr/package.json) · [历次适配记录](docs/port-history.md)

0.1.46 蓝牙音频更新中，基础程序包内置 PipeWire / WirePlumber 和 AAC / LDAC 插件。新装、0.1.45 升级到 0.1.46、应用中心和离线修复已通过 QEMU 安装测试。连接的 Orange 笔上保留本地 PipeWire AAC 会话，已验证默认耳机输出及退出重连；短促颤音是否消失仍待用户确认。[蓝牙接入与验证范围](docs/bluetooth-audio.md)

| 设备及系统 | 目录与安装器 | 已有实机记录 | 下一项验收 |
| --- | --- | --- | --- |
| RK3562 Orange V10，`rockchip,rk3562-orange-v10`，aarch64，Linux 5.10.160，glibc 2.36 | 桌面 0.1.44 回退版，Falcon AMR 0.1.33，`falcon-aarch64-glibc` | 0.1.44 复用 0.1.41 的全部 14 个原始分包，逐包长度及 SHA-256 一致，发布序号递增为 20。 | 在安装器选择「修复框架」，验证重新进入桌面、蓝牙耳机输出和既有应用。[profile](catalog/profiles/rk3562-orange-v10.json) |
| RK3562 MELON V10，`rockchip,rk3562-melon-v10`，aarch64，Linux 5.10.160，glibc 2.36 | 目录已登记 profile 与板级 `catalog/prepare-melon.sh`；尚无发布分包 | 只读采集完成，硬件画像与 Orange 同族（见下节）；未做实机安装与会话启动 | 准备 `gpu-melon` 与 program 树，用 `compose-release --part` 组包后验证首次进入、面板与触控、Home 恢复、音频与 Wi-Fi |

2026-12-09 用户反馈 0.1.43 浏览器启动失败、已连接耳机无法选择为输出设备后，线上目录回退到 0.1.41 的运行内容，并以 0.1.44 发布以兼容安装器的发布历史校验。应用目录恢复为 LocalSend、PiliPlus、YetEaseMusic 和 FluffyChat，音频使用 PulseAudio / BlueALSA。真机验收待设备重新连接。

| Orange 功能 | 已记录的结果 | 待验证的操作 |
| --- | --- | --- |
| 面板、触控、旋转 | 真机 Wayland 竖屏为 266×960，DRM 扫描为 480×960。触控曾打开、关闭快捷面板，用户确认横竖旋转方向。 | 在当前版本检查两个方向的四角命中、系统键盘和边缘返回。 |
| 长时间熄屏后唤醒触控 | 0.1.38 在面板和背光亮起后恢复仍挂起的触控。ARM64 模拟测试覆盖熄屏 30 分钟、背光延迟 2 秒和驱动再次挂起。 | 在真机长时间熄屏后按电源键，检查锁屏上的首次点击和滑动。 |
| 系统键盘 | 0.1.39 的横屏拖动边界、缩放、按键尺寸和拼音测试通过。ARM64 模拟安装从 0.1.38 升级后保留应用与设置。 | 在笔上检查竖屏窗口随键盘缩放、横屏边缘调整时的描边，以及 FluffyChat 的彩色 Emoji。 |
| 桌面、设置、电源 | 设置在真机上选择 Mali-G52 并打开窗口。实体笔曾接管显示并恢复原系统；电源与 Home 的现场记录见移植历史。 | 记录当前版本连续两次进入、Home 返回、短按亮灭屏后的操作结果。 |
| UPower 电池状态 | 0.1.41 的启动脚本在隔离桌面字体挂载前启动 UPower。真机从 Falcon 进入桌面后，D-Bus 电量、充电状态与 sysfs 一致，重发 USB 内核事件后更新时间刷新。 | 实际插拔充电线，检查桌面电池控件。 |
| 网络与音频 | 已接入固件 Wi-Fi 服务；桌面 0.1.34 接入已配对耳机的 A2DP 输出。 | 记录重连、耳机出声、断开后回到扬声器的真机结果。 |
| PiliPlus | 真机有 266×960 首帧和 H.264 短片硬解定位记录。0.1.31 的点播及直播弹幕在随包字体环境验证。 | 在当前包分别复测点播、直播弹幕以及连续播放后的定位。 |
| LocalSend | 目录提供 1.19.0 移植，含窄屏窗口、渲染和通知补丁。 | 两台设备互发文件，确认接收位置、完成通知和再次启动。 |
| YetEaseMusic | 目录提供 0.2.14 移植，0.1.30 桌面加入 PulseAudio 播放路径和窄屏布局。 | 在线选曲、暂停、切歌，分别确认扬声器及耳机实际出声。 |
| FluffyChat | 目录提供 2.11.6 移植，含系统文件选择、密钥环和加密存储接入。 | 用测试账号在笔上收发消息、保存附件，退出重开确认会话恢复。 |

应用 ID 和可执行文件以[应用目录](catalog/apps.json)为准。核对某项时，在相应行写上日期、桌面或 AMR 版本、具体操作和结果，并链接到 PR、issue 或仓库内的测试记录。可使用「资料收集」「主机验证」「QEMU 验证」「真机部分通过」「真机通过」描述实际范围；遇到阻塞写明失败步骤和下一次可做的检查。新机型可在收集资料时先加入本表，确认固件匹配和可安装组件后再加入服务目录。

0.1.47 增加独立的 GNOME Web 测试应用。Orange 真机已确认主窗口和网页进程的 Mali-G52 renderer、HTTPS 页面状态 200，以及 JavaScript / 存储 / Canvas / WebGL / history 检查通过；固件网页进程沙箱、触控及未测功能限制见[浏览器记录](apps/epiphany/README.md)。

## MELON 采集记录（2026-12-12）

真机为 X6 Pro（YDPX6-2）。以下字段来自只读命令，不含序列号、MAC 或其它设备标识。

| 采集项 | 结果 | 与 Orange 的关系 |
| --- | --- | --- |
| `uname -m` / `uname -r` | `aarch64` / `5.10.160` | 一致，同一启动器 ABI 适用 |
| `/proc/device-tree/compatible` | `rockchip,rk3562-melon-v10`、`rockchip,rk3562` | 板级串不同，故需独立 profile |
| `/proc/device-tree/model` | `Rockchip RK3562 MELON LP4 V10 Board` | 板型差异 |
| glibc | 2.36（Buildroot） | 一致 |
| GPU | `Mali-G52 1 cores r1p0 0x7402`，`/dev/mali0` 存在 | 同族 GPU，驱动分包仍需按板准备或验证复用 |
| DRM | `card0-DSI-1` 模式 `480x960`；另有 `card1`、`renderD128/129` | 与 Orange 的 DRM 480×960 一致 |
| 触控与按键 | `fts_ts`（`event1`）、`rk805 pwrkey`、`adc-keys`、`Typec_Headphone` | 触控控制器与 Orange 同名 |
| 运行时 | `/usr/lib/libquickjs.so` 636808 字节；`/usr/bin/miniapp`、`miniapp_cli` | 同族 Falcon 运行时 |
| 安装根 | `/userdisk` 53G，已用 5.8G，可用 44G，可写；`/userdisk/denial` 已存在 | 容量足够 |
| 音频 | 固件常驻 `bluealsa --profile=a2dp-source`，存在 `pcmC0D0p/c` | **待确认**与 Orange 0.1.46 起的 PipeWire/WirePlumber 是否冲突 |

### 启动器在本机的实测表现

本机已安装并运行启动器 0.1.35，它正确定位到自身板型与内核：

```text
{"arch":"aarch64","board":"rockchip,rk3562-melon-v10","kernel":"5.10.160","launcher":"0.1.35", ...}
正在连接应用目录
此机型暂无适配版本（rockchip,rk3562-melon-v10，内核 5.10.160）
```

由此可确认两点：`falcon-aarch64-glibc` 启动器在本板可以加载并运行，设备上报字段
正确；提示「暂无适配版本」的原因是目录里没有该 compatible 的 profile，而不是
ABI 或硬件不兼容。登记本 profile 后，服务端即可按 `compatible` 精确匹配该机型。

下一项验收按上表右列执行；在写入「真机通过」前，本机型只作为目录登记，不进入在线发布。
