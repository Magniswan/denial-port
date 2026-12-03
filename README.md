# RK3562 词典笔 Denial 兼容性验证

本项目打包 Denial v0.6.9 的官方 ARM64 compositor、Flutter 引擎和桌面资产。
上游提交是 `0418bb0c4060b495b22e5f7e0ed932202589ba51`，对应源代码在相邻的
`../denial` 仓库。加载器和依赖库都来自运行时目录。

词典笔的 Buildroot 固件使用 glibc 2.36，而官方 `deniald` 引用了
`GLIBC_2.39`。探针用 Debian ARM64 glibc 2.41 单独启动 Denial，避免改动固件的
`/lib`、`/usr` 和系统加载器。Denial 和引擎等上游许可证保留在解包后的官方目录。
包内未包含从词典笔提取的 Mali 驱动。

## 构建与验证

`../downloads` 保存两份官方 Denial ARM64 Debian 包、glibc 2.41 Debian 包、
Noto 字体及其许可证，以及前一个 ARM64 测试准备的 `pilot-arm64/inventory.tsv` 和对应包。
构建脚本在解包前校验 Debian 包的 SHA-256。

```sh
sh tools/build.sh
PEN_QEMU_AARCH64=../downloads/qemu-host/usr/bin/qemu-aarch64 sh dist/runtime/tools/probe.sh
tar -czf dist/denial-rk3562-arm64-probe.tar.gz -C dist runtime
```

QEMU 用户态验证通过了依赖解析、官方 `deniald --version` 和官方 Flutter 引擎
`dlopen`。引擎报告 AOT 模式。探针在原生 ARM64 上无需设置 `PEN_QEMU_AARCH64`。
探针不会接管 DRM 或触控。

真机首次接管显示还需验证 Rockchip 的 DRM 原子提交、Mali 的 EGL/GBM 缓冲区、
屏幕的有效区域和方向、触控，以及退出后恢复 Falcon。完成这些检查前，本目录用于验证
官方 Denial 程序及其运行时。

## Falcon AMR

使用 Node 18 和 aiot-vue-cli 1.0.32 生成 Release AMR。构建前需在
dist/delivery/ 准备运行时的 SHA256SUMS、对应源码索引和 Flutter 引擎源码锁定表。
构建会把 Denial、隔离运行时和源码说明一起放进 AMR。

    powershell -ExecutionPolicy Bypass -File tools/build-amr.ps1

产物为 dist/8001779591038452.0_1_6.amr，Falcon 启动页为 index。检查环境会
加载 Denial 和 AOT 引擎。启动桌面使用 RK3562 Orange 专用控制进程，验证
守护进程链和实体键后，临时退出 miniapp，运行 DRM 检查并启动 Denial。
按 Home 退出并恢复 Falcon。按电源键暂停或恢复 Denial 并切换背光。
Denial 启动失败或退出时，独立的恢复进程负责恢复原界面。

当前桌面路径依赖同一台笔上的 Flutter Material 3 AMR 0.2.2 的 Mali 运行时。
Denial 带有 EGL 1.4 同步接口适配层，构建时链接本地已核对的 Mali 库。
Denial AMR 中不打包专有 GPU 库和内核模块。

0.1.4 的 Mali 适配器将 Impeller ESSL 300 着色器中的 std140 UBO 声明
转换为普通结构体 uniform，并让 Flutter 引擎使用其 GLES2 uniform 上传路径。
底层仍使用 GLES3 上下文。实际截图验证了原先缺失的壁纸和时钟区域。
面板可见区域和触控映射仍在适配。

0.1.5 为 Orange 的 hyn_ts 触屏创建临时 udev 触屏标记，让 libinput 能识别
并打开输入设备，并指定隔离运行库内的 libinput quirks 路径。退出桌面时删除
本会话创建的标记，保留固件已有的 udev 数据。实际输入验证覆盖了点击打开
快捷面板以及点击面板外关闭。该修复恢复了触控事件接入，显示区域的裁切问题仍需适配。

0.1.6 是可见区域适配的实验候选包。打包时通过 `-CompositorCandidate`
指定从相邻 Denial 仓库编译的 ARM64 `deniald`。候选源码提交为
`f0cd6fa`，完整源码、提交号和二进制校验值随 AMR 一起保存。
该版本从设备固件读取可见区域及方向，让合成器按可见区域排版，
保持 DRM 控制器原始时序，同时校准触控范围。没有内置固定屏幕分辨率。
Mali 适配层新增编译及链接错误日志和失败着色器源码记录。

本地 WSL 的 Rust 工具链位于 `/opt/denial-rust/toolchain`，包含 ARM64 target。
`sh tools/build-compositor.sh` 只构建合成器，使用已经解包的同一套 ARM64 运行库。
随后运行 `tools/build-amr.ps1`，默认读取 `dist/deniald-panel-candidate`。

本地 ARM64 编译检查、可见区域边界测试和触控端点计算已通过。

### 0.1.9 桌面和硬件

Orange 真机的 DSI 模式为 480×960，可见面板为 266×960。固件横向布局为
960×266，旋转 270°，扫描区从 x=107 开始。触控的原始范围为
0–480、0–960，横轴触控偏移为 113。启动器从固件和连接器读取这些值。
缺少有效屏幕描述时使用 DRM 模式，触控路径来自固件设备配置。
`DENIAL_FIRMWARE_PROFILE`、`DENIAL_TOUCH_DEVICE`、`DENIAL_TOUCH_CALIBRATION`
和 `DENIAL_PANEL_SCALE` 可覆盖自动检测。可在 Denial 状态目录创建
`hardware.conf`，按 `KEY=value` 每行填写一项。也支持
`DENIAL_DRM_CONNECTOR`、`DENIAL_HOME_DEVICE`、`DENIAL_POWER_DEVICE`
和 `DENIAL_BACKLIGHT`。Falcon 接管及 Mali 模块仍受已支持的 Orange 系统约束。

Denial 优先复用现有 PulseAudio。如果固件没有运行 PulseAudio，会启动会话
专用服务并检测 ALSA 播放设备。支持命名 `speaker` 路由的固件会保留原厂
扬声器及混音器配置，必要时使用 `aplay` 接收 PulseAudio PCM。
`DENIAL_ALSA_PLAYBACK_PCM` 可选择其他 ALSA PCM。蓝牙管理使用固件的 BlueZ，
会话 PulseAudio 在可用时订阅 BlueZ 音频设备。Orange 的 BES 传输层在
Denial 会话内唤醒，BlueZ 仍负责开关和配对，退出时恢复原来的关闭状态。

设置、LocalSend 1.19.0 和 Kruftle 0.2.14 通过私有桌面运行时加载。
`tools/build-desktop-runtime.sh` 验证 Debian ARM64 依赖与两个官方 Release
包的 SHA-256，并生成 `dist/denial-desktop-apps-arm64.tar.gz`。脚本使用
`../downloads/desktop-arm64/inventory.tsv` 和现有的 `pilot-arm64` 清单，
以及 Debian Bookworm 的 `libopengl0_1.6.0-1_arm64.deb`。在词典笔上用
`gzip -dc` 和 `tar -xf -` 将归档中的 `desktop-apps` 目录解包到启动器的
Denial 状态目录。若需使用本机已有的
Mali 运行时，可在同一状态目录提供 `gpu-runtime`，或设置
`DENIAL_GPU_RUNTIME_DIR`。启动器执行同一套校验。

手机模式键盘黑屏尚待实机复现和诊断。

### 设置的 Mali Wayland 试验

0.1.11 可以在 `hardware.conf` 里通过 `DENIAL_SETTINGS_MALI_DIR` 指定私有
Mali 驱动目录，使用 `mali/libEGL.so.1` 和 `mali/libwayland-egl.so.1` 的布局。
设置启动器先创建一个不可见的 Wayland EGL 面，验证 Mali GLES 绘制、读回与
缓冲提交。探测失败或设置以非零状态退出时使用 Lavapipe。探测结果写到
会话运行目录的 `settings-egl-check.log`。本机现有 Vulkan 驱动没有 Wayland
表面扩展，已试的两个备用 Mali EGL 驱动也未通过在线初始化。

### 0.1.12 词典笔适配

小屏应用初次收到窗口配置时，合成器会发送按当前工作区换算的尺寸。
明确请求固定尺寸的应用仍由应用决定是否响应。支持 XDG 全屏的应用可用
`Super+F` 进入或退出全屏。电源键由 Denial 处理短按亮灭屏，Home 键仍能退出桌面。
唤醒锁屏后使用 Denial 原有的认证。

默认设置目录为 `<Falcon dataDir>/denial/config`，应用数据在同目录的
`data`。可在 `hardware.conf` 中用绝对路径设置 `DENIAL_PERSIST_DIR`。
首次指向新目录时会迁移其中尚未存在的配置、应用数据和状态子目录。
随手记保存到 `data/pen-notes/note.txt`，设备工具拍摄的 JPG 放在
`data/Pictures`。

桌面运行时增加随手记的 Flutter ARM64 Release 和设备工具。随手记带
拼音键盘。设备工具可通过固件的 wpa_supplicant 扫描和选择网络，并在
会话中添加 WPA/WPA2 网络。可用 `DENIAL_WIFI_INTERFACE` 或
`DENIAL_WPA_CONTROL_DIR` 指定接口。相机入口支持提供 MJPEG 格式的
V4L2 采集节点。其余固件相机接口需要在对应设备上确认。

0.1.13 在设备工具中加入无线接口开启操作，并复用固件的 GStreamer，
让支持 NV12 的相机也可以保存 JPEG。
0.1.14 在有道 Orange BES 固件上调用原厂 Wi-Fi 服务开启无线接口，
其他设备使用标准 Linux 网络接口。

### 0.1.15 设置 GPU 与电源适配候选

设置默认的软件 Vulkan 路径与桌面 Mali GLES 是两个独立的渲染器。
本候选为现有、已校验的 Mali GBM 运行时增加私有 Wayland EGL 桥接，
使用 linux-dmabuf 提交 GPU 缓冲区，不经过 CPU 像素读回。
设置每次启动先运行无窗口角色的 GPU 探针，检查 Mali renderer、
红/绿像素读回、缓冲提交与 16×16 到 24×20 的窗口缩放。
探针通过后禁用该进程的 Vulkan ICD，使 GPUI 使用 GLES；失败时仍使用
Lavapipe。`run/settings-egl-check.log` 保存原因，`run/settings-renderer`
记录启动器选择的路径；此文件不等于 GPUI 实际适配器或流畅度证明。
私有驱动不会替换固件图形库。协议文件来自 wayland-protocols 1.36 的
`stable/linux-dmabuf/linux-dmabuf-v1.xml`，保留上游许可。

电源键短按经 Denial 的 DPMS 亮灭屏，长按 500ms 打开原有电源菜单。
菜单继续沿用明确确认后执行的流程；词典笔使用私有固件 adapter 查询
重启、关机能力，关机调用原厂 `safe_powerdown nodelay`，接电时可能进入
固件的充电重启路径。OTA 进行中拒绝这两项操作。整机休眠及冬眠尚未
完成外围设备和唤醒适配，因此返回不支持。没有新增全局 D-Bus 服务，
词典笔会话停止重试不存在的 logind 锁屏、休眠监听器。

构建和自动检查：`tools/build-settings-gpu.sh`、
`tools/test-settings-renderer.sh`、`tools/test-pen-system.dart`、
`tools/test-power-policy.rs`。当前候选的源码、ARM64 编译、启动器失败路径、
系统能力查询及电源策略测试已通过。GPU 桥接的实机缓冲提交、GPUI 设置
渲染器、持续操作帧率和电源菜单实体按键验收仍待 Denial 桌面开启后完成。

### 0.1.16 下拉通知栏布局

修正手机模式通知栏的参考画布约束：先给子树完整的参考尺寸，再缩放到
实际屏幕，避免小屏下二次压缩布局。高度小于 360 的输出使用紧凑时钟和
日期，状态栏前景、快捷设置和通知页共用同一套未缩放逻辑尺寸；通知滚动限制在
内容区域内。快捷开关按实际字号预留文字高度，设置和电源按钮保留 44px
触摸区域。桌面模式的通知选项与历史改用同一滚动区域，防止固定头部挤走
通知。`tools/test-shade-layout.dart` 覆盖 266/320/360/960 高度、1–2 倍字号
与安全区，共 24 组几何检查。视觉遮挡与实际触控效果由用户在设备上确认。
