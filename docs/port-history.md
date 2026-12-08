# RK3562 词典笔 Denial 兼容性验证

本项目打包 Denial v0.6.9 的官方 ARM64 compositor、Flutter 引擎和桌面资产。
上游提交是 `0418bb0c4060b495b22e5f7e0ed932202589ba51`，对应源代码在相邻的
`../denial` 仓库。加载器和依赖库都来自运行时目录。

词典笔的 Buildroot 固件使用 glibc 2.36，而官方 `deniald` 引用了
`GLIBC_2.39`。探针用 Debian ARM64 glibc 2.41 单独启动 Denial，避免改动固件的
`/lib`、`/usr` 和系统加载器。Denial 和引擎等上游许可证保留在解包后的官方目录。
在线安装器按设备配置下发 Mali 驱动分包。

## 2026-12-08 桌面 0.1.34 识别已连接的蓝牙耳机

RK3562 Orange V10 在词典笔系统中连好蓝牙耳机后进入 Denial，音频输出列表会显示支持 A2DP 播放的耳机。耳机断开时会从列表移除。已安装桌面的用户可在 Denial 安装器点「修复框架」获取此更新。

## 2026-12-07 桌面 0.1.31 修复 PiliPlus 弹幕

RK3562 Orange V10 的 PiliPlus 在字体行高无效时会改用随包的中文字体，普通视频和直播都能分配弹幕轨道。在 Denial 启动器中点「检查更新」即可获取此版本。

在仅加载随包字体的 Flutter 环境中，普通视频 `BV1xx411c7mD` 和直播间 `7734200` 的实际弹幕均已显示。从 0.1.30 升级通过本地安装测试。主站及三个镜像均已完整下载并校验 PiliPlus 组件，SHA-256 为 `ee12708330c61f3a040c54a071b21cbdc2b614bb12c4e019d0a361cb037ad0c6`。真机播放待复测。

## 2026-12-07 启动器 0.1.30

RK3562 Orange V10 的启动器正式通道已从 0.1.28 更新到 0.1.30。旧版首页点「更新启动器」，也可以直接安装[正式版 AMR](https://cb.tesbin.top/denial/files/8001779591038452.0_1_30.amr)。

新版采用方块山谷首页。应用库先显示内置目录，未适配的板型可浏览条目，设备页显示板型和内核。下载栏按实际字节约每 100 毫秒更新网速、总进度和已就绪组件数。桌面版本和所选组件相符时，检查更新会直接返回，完整校验仍可从设备页发起。

主站和三个镜像均已核对正式目录、完整 AMR 及 HTTP Range。包大小为 2,761,515 字节，SHA-256 为 `af4a55fa1be3fd3bb76aff55ce739cd6d5543cffa680ce458a15ce30ce4ee951`。使用 0.1.28 包内的 ARM64 更新程序、模拟 Orange 身份和宿主机公网连接验证了目录匹配、下载、校验与最新版复查。本次发布没有连接实体词典笔。

## 0.1.30 网易云播放和小屏布局

RK3562 Orange 的固件把 ALSA 默认播放设备指向需要 `rockaa` 的扬声器。YetEaseMusic 在 Denial 会话中用 ALSA 的 `pulse` 设备打开音频流，跟随桌面选择的输出。原版在两首在线歌曲开始解码后均报 `snd_pcm_open` 错误。

竖屏的歌单、专辑和歌手页将操作按钮移到封面下方，窄屏歌曲列表给歌名和歌手留出空间，底部歌名与切歌按钮分两行。歌曲列表和播放队列支持单击播放。横屏歌词页可并排查看封面、歌曲信息和歌词。

## 0.1.26 音乐和共享运行库

在启动器的应用列表勾选 YetEaseMusic 即可安装。RK3562 版使用上游 0.2.14，
通过网易云搜索歌曲和歌手。YetEaseMusic、LocalSend 1.19.0 和 PiliPlus
共用 Flutter GTK 3.47.9 与 ICU 数据。音乐和文件传输各自保留独立的设置与数据。
只有选装 PiliPlus 才需要下载 WebKitGTK、mpv 和 RK3562 视频解码组件。

在现有 ARM64 构建环境中，先运行 `tools/build-localsend-aot.sh` 和
`tools/build-yetease.sh`，再运行 `tools/build-amr.ps1` 生成发布分包。
音乐构建脚本从相邻的 `yeteasemusic` Git 仓库读取锁定提交，应用词典笔的小屏补丁。

## 0.1.27 应用列表、硬件渲染和音乐播放

应用列表优先使用已匹配固件的本地目录，首次安装使用随启动器携带的 Orange 目录。目录不可用时仍显示已知应用，联网刷新限时 12 秒且保留现有列表。小屏启动器改为纵向大触控按钮。

网易云和 LocalSend 在 Mali Wayland/EGL 探测通过后使用设备 GPU，并为网易云补齐 ALSA PulseAudio 插件。网易云的小屏播放栏、播放页封面和歌曲列表停用持续旋转动画及播放页背景模糊。音频缓冲长期不消费时播放器会报错停止，避免播放线程无限等待。

## 0.1.25 本地候选版的应用依赖

PiliPlus 的应用分包约 13.0 MB。剩余依赖按 WebKitGTK 4.1、mpv 2、Flutter GTK 3.47.9、RK3562 编解码库和共用的 ARM64 库分别下载。首次安装 PiliPlus 合计约 141.5 MB。只安装桌面或 LocalSend 时，新启动器会跳过这五包。

新增应用可在发布清单的对应分包上用 `requires` 声明兼容的组件名。例如网页应用可声明 `["webkitgtk-4.1"]`，安装器会自动加入其基础库依赖。清单内组件须出现在引用它的分包之前，并标记 `"component": true`。应用从本次安装目录内的 `components/<组件名>/` 引用对应文件。PiliPlus 在原库路径保留相对符号链接；需要独立 Flutter 引擎的应用应按构建版本匹配。安装器按分包哈希复用缓存。0.1.24 及更早的在线启动器会将新增组件当作基础包，更新启动器后可按需下载。

## Falcon 在线安装器 0.1.24

发给用户的文件是 [Denial 启动器 AMR](https://cb.tesbin.top/denial/files/8001779591038452.0_1_24.amr)。在笔上打开「下载 / 更新」会匹配固件、下载各组件并校验。完成后「启动桌面」使用本地版本。当前发行配置是 ARM64、`rockchip,rk3562-orange-v10`、内核 `5.10.160`。自桌面版本 0.1.22 起，Orange 首次安装会自动下载 Mali-G52 用户态库、EGL/GBM 适配和对应内核模块，存入该桌面版本的独立目录。旧独立目录、配置和应用数据可继续使用。

- 「下载 / 更新」首次安装桌面、共享依赖和 Orange GPU 驱动。「应用列表」按当前机型展示 Flutter 应用、下载大小与安装状态。点选后可用「下一项」继续多选，再点「安装所选」。升级会保留已安装的应用。
- 「启动器更新」检查当前机型的 AMR 目标，有新版时下载并核对 SHA-256、包内 AppID 和版本，再退出交给 Falcon 安装。0.1.23 起可在笔上自更新，更早的版本需要先手动安装新版 AMR。0.1.24 会检查 Falcon 返回的 JSON 成功码，失败时保留下载包和安装日志。后续发布用 `catalog/make-release.py --launcher <AMR>` 写入启动器更新目标；同一桌面发布可以单独更新启动器目标。
- 后端入口 `GET /denial/v1/resolve` 按协议、架构、内核和设备树 compatible 返回发布记录及镜像列表；无匹配或匹配歧义返回 409。只有清单查询需要控制面。静态分包走三个雨云节点公网直连的独立 Nginx 虚拟主机，使用清单下发的 TLS 证书指纹，主控是最后的文件下载源。
- 分包为共享文件、Denial 运行时、桌面依赖、LocalSend、PiliPlus、Orange GPU 驱动和词典笔程序。每包以 SHA-256 命名。中断后重用已校验组件和部分下载，展开后删除压缩包。安装目录与组件缓存共用硬链接，计算空间时对安装根目录一次运行 `du -sk`。正式切换前在目标引擎校验 AOT。
- 构建入口是 `tools/build-amr.ps1`，主机侧分包器要求 Linux 和 Python 3.11+，静态下载器使用 Go。输出在 `dist/online-0.1.22/release.json` 和该目录列出的内容哈希文件。完整源码包可从服务的 `/denial/files/sources/0.1.22/` 下按文件名下载。
- 新机型需要提供其 ABI 能加载的 Falcon 原生桥和下载器、设备专用运行包、`prepare-device.sh` 与实际兼容性证据。相同启动器 ABI 的机型可新增服务端 profile，与其他 profile 共用相同哈希的组件。更换 CPU ABI 需要对应的启动器构建。
- `catalog/make-release.py RELEASE MIRRORS STATE` 从已发布状态追加版本。保留 `STATE/catalog.json` 和 `STATE/blocks/`，每块记录 profile、序号、上一区块和分包哈希。控制机和镜像分别验证完整历史再提供清单。签发权在发布运维端，未设置多节点投票或公链交易。变更镜像地址或轮换私有证书时更新清单中的镜像元数据。
- 验证命令为 `python catalog/test_catalog.py`、`go test amr/downloader/main.go amr/downloader/main_test.go`、Linux 下的 `python3 tools/test-online-install.py dist/online-0.1.22`。后者使用真实分包和 QEMU ARM64 AOT，模拟网络与设备型号，在没有预装 GPU 运行时的目录中验证实际驱动分包。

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

### 2026-12-05 直接更新安装目录

本次不生成 AMR。设备选中 `/userdisk/denial/releases/local-piliplus-20261205`，
`/userdisk/denial/use-installed-release` 让启动页使用当前已校验的独立目录，
不再每次把 `current` 改回包内版本。目录更新模式下，“安装 / 修复”校验当前目录，
避免选回包内旧程序；首次安装仍走完整的包内安装。
设备现用 a 槽的 `assets/install-denial.sh` 已同步此入口逻辑；原脚本、
上次选择、LocalSend/Kruftle/随手记程序和桌面配置备份位于
`/userdisk/denial/backups/ordinary-apps-20261205`，用户应用数据保留。
随手记的拼音词表单独保留给系统键盘，普通应用入口不再重新生成。

固件存在 `axis_data`/`report_active` ABI 时，启动器为合成器设置
`DENIAL_SENSOR_AXIS_DATA`，退出恢复原先报告开关；其他设备仍使用原有
系统服务。`DENIAL_SENSOR_AXES` 可配置有符号的两个轴（此笔 `x,-y`）。
加速度后端在独立线程每 200ms 读取，半秒防抖，平放、斜角和无效数据
保留上一朝向，沿用桌面的旋转锁。用户已确认此笔横竖旋转方向正常。
`tools/test-pen-orientation.rs` 测试实际解析/分类代码，
`tools/wayland-output-info.c` 只读查询 `wl_output`，不创建窗口或截屏。
真机协议确认竖屏输出 266×960，底层 DRM 时序保持 480×960。

`tools/build-compositor-local.sh` 将构建源码副本放到 WSL 的
`/opt/pen-mobile-build`，构建缓存仍在 `/opt/denial-rust/target`，
Windows 源码保持为编辑入口，避免 Cargo 对 Windows 文件系统反复读小文件。

目录补丁位于 `dist/directory-update-20261205`，应用脚本为
`tools/apply-directory-update.ps1`。补丁包含 PiliPlus 的原生启动、全屏窗口、
文档目录和 PulseAudio ALSA 插件适配，以及新的桌面壳：竖屏通知栏和控制区
分离时钟/操作行，窄屏 Wi-Fi/蓝牙各占一行，详情按钮点击区为 44 逻辑像素，
支持长按有详情页的开关。取消底部键盘呼出手势；词典笔使用输入请求和显式
键盘按钮呼出，横屏为可拖动、可收起的浮动键盘，原生触摸区同步移动。

直接修改 AMR 安装槽中的脚本还必须更新 `manifest.json` 的 `cert`：
此次仅重算 `assets/install-denial.sh` 的 `size` 和 `md5`，保留其他条目及
固件添加的 `props.addDesktop` 属性。准备现场补丁时传入
`prepare-directory-update.py --with-shell --installed-manifest build/device-reconnected-manifest.json`，
脚本拒绝除该属性以外与原包不同的清单，
并备份修改前清单。`tools/test-launcher-md5.py` 覆盖证书、重复运行和未知
清单拒绝；不会关闭 Falcon 校验，也不会生成新 AMR。
新增键盘图标使用与引擎同一字体版本的完整 MaterialIcons，放在本地壳资源
覆盖层中，保留共享运行时；字形通过 cmap 检查。壳使用匹配的 Linux ARM64
生成器并通过实际引擎的根 isolate 检查。重连后补丁已写入并启动：新桌面进程
映射的壳 SHA-256 与候选一致，Wayland 查询返回 266×960，PiliPlus 也提交
266×960 首帧并持续运行。应用私有目录查询工具补齐了固件缺少的
`xdg-user-dir`，文档目录报错已消失。后台启动等待 nohup 设置好信号处理后
再结束 ADB shell。通知栏、长按和浮动键盘的触控视觉，以及视频播放和声音，
仍由用户实机验收；自动旋转方向此前已由用户确认。

### 2026-12-05 键盘细化候选

键帽按实际尺寸取约 14–20px 字号、至多 6px 圆角；266px 窄屏使用
2.5px 键间距和 4px 外边距，避免窄键成为胶囊和大字被动缩小。横屏浮动面板
在此笔为 560×222，拖动、候选、语言和收起合并在同一工具栏中，保留底部
导航空间；竖屏按宽度控制键区高度。绘制和原生触摸区域仍共用几何模型。

中文候选改为横向滚动及展开选字，显示拼音，不再只保留两个汉字候选。
基础表从仓库现有的 Rime pinyin-simp 构建，保留单字候选、常见短语和简拼，
补入词典笔和视频场景常用词；本次共 65,136 条输入条目、49,530 个查询键。
字典支持全拼、前缀补全和简单词组拼接，并保留原始拼音候选。补全按原始词频
预建索引，优先于未经确认的拆字组合。明确的撇号
音节边界优先；这是本地轻量词典实现。新表带上游许可、作者和来源哈希。

选择过的中文词会在本机排序靠前，数据在
`$XDG_STATE_HOME/denial/osk-pinyin.json`，最多保留 256 组拼音、每组 8 个选择。
只在非敏感的普通文本输入场景启用中文词典；损坏的学习文件不阻止基础输入。
拼音未确认时，回车先确认候选，下一次再发送回车；标点先确认候选再输入
中文标点，切换语言也不会直接丢掉输入中的拼音。

`tools/test-osk-pinyin.dart` 覆盖全拼、简拼词条、候选、分词、音节边界、
学习恢复、损坏数据和缺失词典重试；`tools/test-osk-key-metrics.dart` 与
`tools/test-keyboard-layout.dart` 覆盖字体/圆角约束、横屏按键高度、拖动和导航边界。
`tools/build-keyboard-polish.sh` 构建匹配的 ARM64 壳；
`tools/prepare-keyboard-polish.py` 与 `tools/apply-keyboard-polish.ps1` 提供
独立的目录更新。只替换系统键盘壳和字典，保留用户学习数据。
写入前检查文件校验与设备实际引擎的 AOT 根 isolate；之前的壳、词表和图标字体
备份到 `/userdisk/denial/backups/keyboard-polish-20261205`。需要重新进入 Denial
激活新壳。重连后补丁已写入，新的 compositor 映射了校验一致的键盘壳，
字典和补全表校验也一致，运行逻辑尺寸仍为 266×960。中文系统 locale 的
Compose 表原先包含不可用的绝对 `/usr/share` 路径，现在按私有运行时设置
`XCOMPOSEFILE`，尊重已有用户覆盖；新会话中组合表报错已消失。
`build/keyboard-polish-device-check.txt` 保存进程映射、资源校验、相关环境和
启动记录。随后修复短候选被强制撑到 180px 的约束，用户已确认未展开
的一行能同时看到多个候选。其余触控手感仍由用户确认。

### 2026-12-05 PiliPlus 输入和媒体修复记录

用户随后反馈 PiliPlus 缺字、返回和按需键盘无效，视频无声且未硬解。
现场 Fontconfig 能找到中文字体，但应用资源只注册了图标字体；候选在应用
FontManifest 中注册 `Roboto` 到私有的中文字体链接，不依赖引擎的系统字体发现。
GTK 原生启动器把桌面发送的 `XF86Back` 映射到应用已有的 Escape 返回逻辑，
为私有 `im-wayland.so` 生成模块缓存并选择 Wayland IM，令编辑器能接到系统键盘。
这三项已写入设备，触控和显示效果仍待用户确认。

移除了 PiliPlus 的强制软件渲染，复用已经验证的私有 GBM/Wayland EGL 桥接，
使用 GLES。实机映射 `/dev/mali0`、Mali GLES/GBM 驱动并提交了 960×266 应用
首帧，不再加载 `swrast_dri.so`。这证明界面 GPU 渲染，不代表视频硬解。
应用日志现在保存在 `run/piliplus.log`，`tools/inspect-pili-session.sh` 只读
检查渲染库、音频流和输出，不截图或读取用户输入。

Orange 扬声器音量沿用 miniapp：通过固件 `sys_config spk_volume` 读取，
仅在用户操作时写硬件并保存原生设置。当前固件使用自身的 101 级扬声器
曲线控制 numid 49，并校验 `libydhal_devices.so` SHA-256 后才选择快路径；
其他固件退回 `hal-audio --volume_set`，不会套用未知曲线。
`tools/extract-pen-volume-curve.py` 可从已校验的固件库重建曲线。固件测试
命令退出前有约两秒清理等待，不能以两秒超时误判音量写入失败。
桌面和 PiliPlus 共用 Denial 的音量协议，播放器媒体流保持单位增益。
启动和退出均不写系统音量，静音零值保留；蓝牙等其他输出继续使用 PulseAudio。
`tools/test-pen-volume.sh` 和 `tools/test-pen-system-volume.dart` 验证原生代理和应用协议。

原 Debian FFmpeg 未包含 RKMPP。离线候选使用 FFmpeg 5.1.8，保留 ABI
`libavcodec.so.59` / `libavutil.so.57`，在应用的 `rk-codecs` 内独立加载；
MPP 共享库来自此笔固件（源码版本字符串 `7d6c3974`），头文件来自
nyanmisaka/mpp 的 jellyfin-mpp 源码。官方 FFmpeg 源码与构建产物在 WSL
`/opt/pen-mobile-build/rkmpp`，下载 SHA-256 保存在 `build/pili-rkmpp-prepare.log`。
`tools/build-pili-rkmpp.sh` 构建时留四个逻辑 CPU；AV1 的 dav1d 解码和
WebP 动图编码均保留。`tools/check-pili-rkmpp.sh` 在 ARM64 用户态验证
H.264/HEVC/VP8/VP9 RKMPP 与实际 libmpv 的解码器发现。

设备重新连接后，H.264 和 HEVC 8-bit 的无窗口硬解已通过，实际 libmpv
报告 `hwdec-current=rkmpp-copy`；H.264 定位后可继续硬解。
FFmpeg 的 MPP 背压处理保留尚未接收的数据包，排空输出后重试，并在
刷新时清除待发送包及 EOS 状态，避免开片丢包和卡住。
目录更新器会先在目标设备上用本地短片解码到 DRM_PRIME 帧，成功后才为
PiliPlus 选择新库。该无窗口测试不证明实际网络视频已使用硬解；还需应用
播放时确认其实际解码器、驱动占用与声音。继续保持不打包 AMR。

2026-12-05 已直接更新设备目录。合成器实际映射新的音量后端，PiliPlus
实际映射新的 AOT 和 `rk-codecs`；字体及已确认的键盘候选栏保持原文件。
重启桌面、启动播放器后原生音量仍为 0，协议也返回 0；同值写入及回读约
0.25 秒。目录更新前 H.264 硬解和定位恢复预检通过。PiliPlus 网络视频的
解码日志、实际滑动音量和听感仍待用户操作确认。

### 2026-12-06 PiliPlus 播放负载与稳定性

现场实际库为 mpv 0.35.1，只支持单个 `hwdec` 名称。相同本地 H.264
短片使用 `rkmpp-copy` 能硬解并在定位后恢复；`rkmpp-copy,auto-safe`
被当作不支持的完整名称，回退软解。笔端读取旧设置时会解析首选项，
将自动模式和 RKMPP 直通模式转换为已验证的 `rkmpp-copy`；明确选择
`no` 仍使用软解。设置页使用硬解/软解单选，其他平台保留原有配置方式。
每次打开视频重新读取并应用设置，避免复用播放器时保留第一次的解码选择。
视频纹理在软解时也保留 GPU 呈现；解码诊断改为开片及每 30 秒查询，
减少 UI 线程的同步跨层调用。

笔端主播放器在私有 `XDG_RUNTIME_DIR` 下开放带进程号的本地 mpv IPC
套接字，用于查询进度、暂停和实际解码器；不开放网络端口。旧数据和
账号保持原目录。`tools/apply-pili-player-update.sh` 校验目标固件和文件，
备份原 AOT、可选视频插件与校验清单，只替换对应文件和清单项；
`tools/sample-pili-load.py` 只读采样 CPU、RSS、可用内存、温度和 GPU。

首个硬解候选现场短采样中，PiliPlus 占整机 CPU 约 16–18%，此前软解
短采样为约 22–23%。这不是长时间连续播放验收；暂停或切走后的空闲
样本单独记录。后续诊断定位到 `_RenderVideoTime` 的无限宽度原生
Paragraph 导致非有限布局，改用标准 Text 布局并通过 266/960 宽度、
字号缩放和时间变化测试。视频输出按实际视图长边限制纹理尺寸，
1080p 视频在本机最大输出为 960×540，解码源清晰度不变；视频插件
修复重建纹理时未释放 export texture/FBO 的泄漏。

日志另有 TLS 读取失败和 HTTP 流提前结束。候选保留字节偏移续传，
启用连接错误与 5xx 重试，退避最多 3 秒，网络操作超时 10 秒。
默认前向缓冲改为 8 MiB/30 秒，后向最多 2 MiB；尊重用户已有设置。
`tools/test-pili-network-reconnect.py` 用设备回环 HTTP 服务器在 200000
字节处断开响应：关闭重连的对照失败，启用重连后从该偏移恢复且
定位后继续硬解。该测试证明故障恢复路径，不代表真实 CDN 永不缓冲。
上述修复仍须以安装后实测确认；不能仅凭硬解恢复声称二十分钟后的
卡住已解决。直接更新安装目录，不生成新 AMR。

### 0.1.20 竖屏应用、固件 Wi-Fi 和设置 GPU

默认从固件 `cfg.json` 读取可见面板，向 Wayland 应用提供竖屏逻辑尺寸。
Orange 为 266×960，扫描时序仍是 480×960，可见区域仍从 x=107 开始。
`hardware.conf` 的 `DENIAL_PANEL_ORIENTATION=firmware` 可沿用固件方向，
也支持 `portrait` / `landscape`。方向不会改变面板裁剪和触控校准。
0° 在合成器配置中写为 `normal`；0.1.18 候选的 `transform=DSI-1,0`
会被解析器拒绝，0.1.19 修正此项。

桌面下拉栏的 Wi-Fi 页面通过会话专用 `pen-wifi.sh` 接到固件已有的
`wpa_supplicant`，不再等待不存在的 NetworkManager/iwd。开关使用 Orange
原厂 `hal-wifi`，DHCP 由固件继续管理。支持扫描、中文 SSID、WPA/WPA2 和
开放网络、已保存连接及遗忘；密码仅通过 stdin 传递。连接操作等待实际关联和
IP，取得 IP 只报告本地连接，不凭此声称互联网可达。

新增 `miniapp_cli start 8001779591038452 desktop` 显式启动页；它仍从
Falcon 进程内启动显示监督器，保留 guardian 祖先进程校验和 Home 恢复。
普通 `index` 入口保留安装/修复操作。此固件把 `--desktop` 当作字面页面名，
需要使用位置参数 `desktop`。

设置的私有 EGL 桥接提供 Wayland/dmabuf 原生窗口服务，配置选择和属性查询
同步声明该能力。底层 GBM 驱动本身不声明原生窗口，之前让 wgpu 把表面判为
不可呈现，返回空格式列表。桥接不伪造 shader/storage 等 GPU 限制；GPUI
能为此 Mali 的零顶点 SSBO 使用现有纹理数据后端。真机诊断已选择 Mali-G52
OpenGL 并打开设置窗口。`run/settings-wgpu.log` 记录实际适配器，
`run/settings-app-gpu.log` 记录程序错误与缓冲提交；探测或程序失败仍回退
Lavapipe。持续操作流畅度与视觉由用户验收。测试为 `tools/test-pen-wifi.dart`、
`tools/test-pen-wifi-helper.py` 和 `tools/test-panel-profile.py`。

`tools/probe-apk.sh` 只读检查 APK 运行前提。当前 Orange 固件没有 Android
运行时、Binder 设备、PID/network/IPC namespaces 或 cgroups；不能直接启动
APK；Denial 的 Droidloom 同样依赖 namespaces 和 Binder，Waydroid 也不能
绕过这些缺口。此检查不修改内核或启动分区。

### 2026-12-05 UPower 独立服务与 Droidloom 条件复查

Orange 真机已运行 Debian 官方 ARM64 UPower `0.99.20-2`。程序和许可证在
`/userdisk/denial/services/upower-0.99.20`，历史数据和日志在同级
`upower-state`；使用固件已有的 glibc、GLib、GUdev 和系统 D-Bus。
没有安装 Debian 系统服务、替换系统库或生成 AMR。

固件 EROFS 根目录只读。`tools/upower-service.sh` 保留原有 D-Bus 配置，
仅给副本加入 UPower 名称和消息权限，再 bind mount 到原配置入口并热重载。
原有 BlueZ 服务继续使用同一个系统总线。`disable` 停止本服务并撤销挂载，
已实机确认原配置恢复且 BlueZ 仍在；设备重启也会自然撤销该挂载。
Denial 的 `run-denial.sh` 在下次启动时按需运行持久目录内的服务脚本。
此次只更新启动脚本和独立服务，运行中的 Denial 未被重启。

固件没有 udev 守护进程，原版 UPower 不能收到 USB 供电变化的 udev 转发。
`tools/upower-kernel-events.c` 只在此 UPower 进程中把 libudev 监听通道改为
kernel，直接接收内核事件，不修改系统 GUdev 或启动额外设备管理器。
已检查 ARM64 ELF、真实加载映射、D-Bus 电池/电源属性、与 sysfs 电量和
充电状态一致、重复启动无重复服务、两次停止/启动及完整撤销/恢复。
通过重新发送 USB 的真实 sysfs `change` 事件确认 `UpdateTime` 更新；
该检查没有拔掉充电线，实际插拔和设置界面显示仍待用户验收。
实测常驻约 5 MB。完整日志在 `build/upower-device-verification.txt`。

固件缺少电池设计容量、循环数、充电阈值以及 logind：电量、温度、电压、
充电状态可读；不据守护进程默认的 Capacity=100 声称电池健康度已测量，
也不声称已支持充电限制、系统休眠或低电自动关机。

构建与目录更新：

```sh
python3 tools/prepare-upower.py
# 将 dist/upower-update 推送至 /tmp/pen-upower-update 后：
sh /tmp/pen-upower-update/apply-upower.sh /tmp/pen-upower-update
# 查看状态或完整撤销本次启动的挂载：
sh /userdisk/denial/services/upower-service.sh status
sh /userdisk/denial/services/upower-service.sh disable
```

构建脚本在 WSL 中运行，下载的两个官方包逐一校验固定 SHA-256，使用本项目
既有 RK3562 交叉工具链构建事件适配库。更新包保存 SHA256SUMS；安装时备份
原服务目录、启动脚本和 release 校验清单。此次备份在设备
`/userdisk/denial/backups/upower-20261205-232421-3612`。

Droidloom 复查仍未通过：Linux 5.10.160 仅暴露 mnt 命名空间，没有 Binder、
PID/network/IPC 命名空间和 cgroups；内存 992 MiB，用户盘剩余约 7.1 GiB。
[上游安装文档](https://github.com/denialwm/droidloom/blob/main/docs/INSTALL.md)
还要求 systemd 用户会话、20 GiB 可用空间，ARM Mali 使用 panfrost/panthor。
此笔现有专有 Mali 驱动不属于该上游支持路径。继续移植需要匹配此固件的
内核源码/构建环境、容器能力和图形适配，复制用户态程序无法补齐。
没有安装或启动 Android，也没有修改内核和启动分区。

#### Droidloom 实机尝试：原生诊断、启动镜像备份与参考 Kconfig

已将官方 `droidloom-runtime-0.1.0-63-aarch64` 的 `droidloom-doctor`
在这支 Orange 笔上原生运行；上游 Release 的 SHA-256 与下载包一致。
官方诊断为 `ready=false`，报告 6 项阻碍。原始输出保存在
`build/droidloom-doctor-device.json`，运行包和源码的固定哈希保存在
`build/droidloom-source-inventory.json`。

额外编译 `tools/droidloom-kernel-probe.c` 并在一次性子进程中直接调用
`unshare`：mnt 成功，pid/ipc/net/uts/user 均为 EINVAL；seccomp 只读查询
返回 ENOSYS；memfd 和 sealing 可用。记录为
`build/droidloom-syscall-probe.txt`。探针不挂载文件系统，不修改设备节点。
这确认了内核缺口，无法靠 chroot 或替换启动脚本绕过。

官方 doctor 的图形结论有局限：这里没有可读内核配置，也没有它查询的
debugfs 元数据，它将 DMA-BUF/sync_file 判为失败；实机符号表存在
`dma_buf_export`、`sync_file_create` 和 `sync_file_get_fence`，此前 Mali
GBM/dmabuf 已实际使用，因此不能把此项解释成已经证明硬件不支持。
它也只检查 render 节点存在，rockchip-drm/RKNPU 节点不能据此视为
Panfrost GPU 后端已经可用。

现场已在本地备份启动分区。
`tools/inspect-droidloom-kernel.py` 提取 FIT 内的原始内核和 FDT，未找到
内嵌 IKCONFIG；设备没有 `/proc/config.gz`，因此未取得原厂完整配置。

已经获取并审计公开参考内核
`gamely-code/kernel_rk3562@5694166b64e754c4f5004b114a30ef208aa76a06`
（5.10.226，包含 `rk3562_linux_dictpen_defconfig`），实机则是 5.10.160。
参考树未找到实机 `rk3562-orange-v10`、`hynitron,hyn_ts`、`gs_mir3da`
和 `hynetek,husb320` 对应匹配项；虽然有另一个 Hyn CST2xx 驱动，不能
据名称推定兼容。这份参考树不能直接替换原厂 Orange 内核，已有
5.10.160 Mali 模块也不能据此直接复用。

`tools/droidloom-kernel.fragment` 提供内核能力参考；
`tools/configure-droidloom-kernel.py` 在独立 WSL 缓存树中合并并解析，
所有请求选项均已实际解析成功，输出 `build/droidloom-reference.config`
及 `build/droidloom-reference-kconfig.json`。这只是参考配置解析结果，
不是已编译内核，更不是已验收的可刷启动镜像。复用缓存的 Linux 5.10
Kconfig 主机工具，不改动旧 GPU 构建树和其配置。

本次未刷写任何分区、未切槽、未重启 Denial，也未启动 Android。
下一步依赖匹配该 Orange 固件的内核源码、配置及厂商驱动；获得这些材料后，
才可合并参考配置、构建镜像并制定实际恢复验证。当前只读备份不等于已验证
设备进入恢复模式和刷回原镜像的流程。

### 0.1.17 独立安装和启动修复

0.1.16 的下拉栏候选误用了 Android ARM64 的 AOT 生成器，产物带有
`android compressed-pointers`，而此处 Linux 引擎要求
`linux no-compressed-pointers`，因此无法创建桌面 Dart isolate。
`tools/build-shell.py` 改用同版本 Linux ARM64 原生 `gen_snapshot`，在
WSL/QEMU 下生成桌面壳。打包前和设备接管屏幕前，`aot-check` 都必须能用
实际引擎创建根 isolate，避免只检查 ELF 架构而漏过运行时不兼容。

AMR 负责离线安装、配置迁移、环境检查和 Falcon 显示接管；主体从
`amr/install-profile.conf` 指定的独立目录运行，Orange 默认 `/userdisk/denial`：

```text
/userdisk/denial/
  current -> releases/<程序归档 SHA-256>
  releases/<SHA-256>/          # 合成器、桌面壳、启动脚本、兼容适配、源码
    runtime -> ../../shared/runtime-<SHA-256>
    desktop-apps -> ../../shared/desktop-<SHA-256>
  shared/                     # 私有 libc/Flutter 与桌面应用依赖
  gpu-runtime/                # 从此设备已核对的旧运行时复制，AMR 不含专有驱动
  config/ data/ .local/       # 配置、应用数据及状态
  latest.log                  # 安装及会话日志
```

首次安装复制旧 Falcon 数据目录中的配置、应用数据、状态及硬件配置，
保留原目录。已存在的新目录数据不会被覆盖；生成的字体链接及应用启动项
会指向独立目录。程序与依赖先在临时目录解包、校验再移入版本目录；兼容
检查成功后切换 `current`。更新失败不会删除用户数据，也不会自动切回旧候选。
首次离线安装包包含程序与依赖归档，因此包体仍较大，但桌面运行不再引用
AMR 的 a/b 槽位，也不再依赖另一个 Flutter AMR 的安装槽位。

```sh
python3 tools/build-shell.py
python3 tools/test-installation.py
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/build-amr.ps1
```

产物为 `dist/8001779591038452.0_1_17.amr`，规范启动页仍为 `index`。
“安装 / 修复”和“检查环境”均不接管显示；“启动桌面”完成安装兼容检查后
才接管显示。Home 恢复原厂系统。视觉与实体触控效果仍由用户验收。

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
