---
name: denial-app-port
description: 为 pen-mobile 的 Denial/Wayland 词典笔桌面移植或接入 Linux 应用。以 PiliPlus 为参照处理小屏触控、Flutter/GTK 构建、原生依赖、应用入口、设备 profile 和可复用的在线安装分包。
---

# Denial 词典笔桌面应用适配

在工作区定位包含 `amr/`、`catalog/`、`tools/` 的 `denial-port`。下文路径相对于它，`../piliplus` 是参照应用的 Git 工作树。Falcon AMR 运行安装管理器，桌面程序在 Denial 的 Wayland 会话中运行。先确认用户要移植的具体应用、已有 Linux 入口和目标设备。

## 先确定可复用的发布单元

1. 从 `catalog/profiles/` 和现有 release.json 查出目标的架构、内核、设备树、可用运行库、应用清单和依赖顺序。新增硬件时记录 Falcon ABI、libc/ELF 解释器、屏幕逻辑尺寸与旋转、触控、图形驱动和应用会用到的设备能力。已验证相同的 Falcon ABI 可以共用一个启动器。
2. 在 `catalog/apps.json` 登记稳定的 `part`、显示标题和相对当前 release 的 `executable`，将 ID 加入相应 profile 的 `apps`。管理器据可执行文件判断安装状态。将应用本体、AOT 和私有插件放入 `desktop-apps/opt/<app>/`。按文件哈希、ELF 依赖和运行验证决定引擎/ICU 等是否可复用，保留原有 SONAME、相对链接、执行位及上游许可。
3. 使用 `tools/compose-release.py` 的现有基础发布和 `--part ID=DIR` 组包。DIR 含 `tree/`，旁边的 `part.json` 可声明 `requires`。应用名来自 profile，独立共享库包标记 `"component": true`。只引入实际调用的依赖。各包中的安装路径应有唯一所有者。多个应用引用同一共享组件时，把相对链接指向发布目录的 `components/<id>/`。
4. 可随应用携带标准入口：`desktop-apps/bin/denial-app-<id>` 放可执行包装脚本，`desktop-apps/usr/share/applications/<id>.desktop` 的 Exec/TryExec 引用该命令，Icon 使用随包的 freedesktop 图标名。0.1.29 起管理器启动桌面时将这个 bin 目录加入 PATH。包装脚本可以通过 `$DENIAL_PORT_DESKTOP/opt/<app>` 定位程序并转交参数；配置、文档、缓存分别使用会话的 HOME/XDG 路径。检查安装、升级和移除后桌面入口是否与当前选中版本一致。
5. 新应用优先使用在线目录。仅驱动、运行时或应用变化时可直接组装桌面发布。更新离线预览或管理器本身才需要重新打 AMR。对桌面内容有变更时设置新的桌面版本；启动器版本在 `amr/package.json` 独立维护。

## 从 PiliPlus 复用具体做法

| 遇到的情况 | 参照与检查 |
| --- | --- |
| Flutter Linux + 原生插件 | `tools/build-piliplus.sh` 用目标 sysroot、Linux ARM64 release 和 `--dart-define=PILIPLUS_PEN=true`。`tools/prepare-pili-sdk.py` 处理匹配的 SDK 和 AOT 工具。`../piliplus/linux/CMakeLists.txt` 安装 native assets 并设置 `$ORIGIN/lib`。`tools/check-pili-native-hook.py` 校验 Dart hook 的目标架构和 sysroot。分别检查 runner、AOT、插件、动态加载的库与辅助进程；用 readelf 检查 ELF、NEEDED、解释器和版本符号。 |
| GTK 找不到资源或窗口被截断 | `amr/desktop-app.sh` 中 PiliPlus 用自己的 ELF 解释器启动，GTK Flutter 根据进程可执行文件定位 AOT/数据。检查从桌面图标启动时的 cwd、私有库和资源查找。`../piliplus/lib/utils/device_utils.dart` 用编译期开关放宽桌面窗口最小尺寸，`../piliplus/linux/runner/my_application.cc` 用运行时开关控制标题栏、全屏和返回键。这两个开关须分别传到各自的入口。 |
| 输入、旋转和前后台 | 按实际 Wayland 输出测试横竖屏、窄边、系统键盘编辑/取消、返回键、Home 后重开。`my_application.cc` 将 XF86Back 接入现有 Escape 导航，转发 touch cancel 和 focus-out。检查拖动、长按等状态在失焦后释放；保留桌面端原有交互。在需要系统输入法时查 GTK Wayland IM 模块、模块缓存和当前会话环境。 |
| 中文方框或用户目录报错 | 对照 `tools/stage-piliplus.py`、`tools/prepare-pili-font-manifest.py` 和 `amr/piliplus-xdg-user-dir.sh`，检查实际打包字体、Flutter FontManifest、fontconfig、Documents/Downloads 和 XDG user dirs。通过共享字体或应用内链接满足实际缺字，避免重复打包整套 CJK 字体。 |
| 媒体、WebView 或音频 | PiliPlus 需要 WebKitGTK 的子进程、mpv、特定解码组件及 PulseAudio ALSA 插件。`tools/package-online.py` 的 `split_pili_runtime` 可追踪其 DT_NEEDED，动态加载的组件需要按调用补齐。图形与硬解按实际固件验证。查看 `tools/inspect-pili-playback.py` 的进程和 mpv socket 选择，通过 hwdec-current、缓存、解码/显示丢帧和 seek 后状态核对真实播放。按报告的时长复测；普通工具应用只验证其实际功能。 |

## 验收一份能安装、能启动的应用

- 文件选择先看锁定版本的 Linux 插件。FluffyChat 的 `file_picker_linux` 通过 D-Bus 调用 `org.freedesktop.portal.FileChooser`，词典笔版使用随包的 GTK `file_selector_linux`。保存 API 若只返回路径，还需写入内容，成功后才显示路径。手机模式的主窗口和声明全屏的选择器使用全屏，带父窗口的小提示沿用自然尺寸。检查横竖屏下的按钮、返回、取消与触摸位置。

- RK3562 Orange 的 GTK Flutter 应用通过 `amr/desktop-app.sh` 选择 Mali GLES。沿用会话的 EGL、Wayland-EGL 和 GBM 兼容库及预加载顺序，在创建 `FlView` 前配置该版本引擎支持的渲染器。用应用日志核对 `selected=mali-gles`、GTK EGL 探针报告的具体 renderer、窗口首帧和尺寸；出现 `selected=flutter-software` 时检查同次探针日志。QEMU 里用 Mesa 验证 OpenGL API 和首帧，物理 Mali 结果单独记录。
- 系统通知走当前会话的 `org.freedesktop.Notifications`。将 `desktop-entry` 设为已安装的桌面文件名去掉 `.desktop`。已有桌面通知插件的应用可直接加 category、会话分组和默认点击回调；其他 Dart 应用可用 `amr/pen_notifications.dart` 和 `amr/notify.c`。用实际新消息或任务完成事件触发，检查标题、替换 ID 及点击后的目标窗口。曲目变化复用服务返回的 ID，并设置 `x-denial-alert=false`。
- 复用上游插件时，在实际分包的库搜索路径下用 `LD_BIND_NOW=1` 冷启动，可发现 ELF 版本号检查漏掉的 GLib 符号。FluffyChat 的 SQLCipher 与 WebKit 系统 SQLite 会共存，构建配方使用 `-Wl,-Bsymbolic`；在新用户目录完成注册、重启并验证加密数据库可读，同时检查会话密钥环。
- 从旧应用包解出 `tree/` 再组包时，连同旁边的 `shared-links` 交给 `tools/compose-release.py`。核对发出的 checksums 包含这些引用，在全新安装后验证真实链接和可执行位。只改 Dart 事件处理时，保留上个版本的中文字体声明、字体链接及设备专用插件。

- 在干净的 Linux 暂存树组包；校验清单、哈希、依赖图、相对链接目标、可执行位和跑在目标 libc 上的入口。真机 BusyBox 的解包路径可用 `gzip -dc FILE | tar -xf -`。
- 从 AMR 应用库安装，确认只新增所需组件；从 Denial 桌面图标冷启动并检查真实进程、首帧和应用主要功能。覆盖升级、停止后重试、移除再装都要保留用户设置。检查第二次打开和退出时的插件、子进程、音频、触控与缓存状态。
- 记录应用提交、SDK/引擎与 sysroot、目标 profile、组件 SHA-256 和实际验证方式。主机依赖检查、QEMU AOT、物理屏幕触控和持续播放分别记录。设备离线时继续完成候选包及可运行的本地验证。
