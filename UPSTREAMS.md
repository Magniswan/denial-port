# 上游项目与署名

Denial 桌面、应用及各自的依赖由下列作者和社区开发。词典笔端维护的内容包括 Falcon 安装器、固件接口、窄屏交互和分包配方。感谢上游作者保留源码、构建说明和版本历史，使这些移植可以核对与复现。

| 项目与作者 | 用于移植的基线及许可 | 词典笔改动与源码入口 |
| --- | --- | --- |
| Denial · Doctor Logix 与 Denial 贡献者 | v0.6.9，GPL-3.0-or-later，第三方材料单列。[原仓库与基线](https://github.com/denialwm/denial/tree/0418bb0c4060b495b22e5f7e0ed932202589ba51) | 可见面板、触控、旋转、电源、桌面壳和应用中心。[词典笔源码](https://github.com/Magniswan/denial-pen) |
| Denial Settings / GPUI Touch · Denial 与 Zed 社区 | Settings 来自 denial-apps 的 `3bd4be0`；gpui-touch 基于 Zed，固定 `442f7f6`，按各自目录许可。[Settings 原仓库](https://github.com/denialwm/denial-apps/tree/3bd4be052fb7e6cb638b67bf153bd5d45d1b8f92) · [GPUI Touch 原仓库](https://github.com/denialwm/gpui-touch/tree/442f7f6ef8e3813aac8e5f66afedb330600df063) · [Zed](https://github.com/zed-industries/zed) | 设置窗口 GPU 桥接和会话密码适配。[构建脚本](tools/build-settings-gpu.sh) · [Settings 补丁](tools/settings-pen-password.patch) |
| PiliPlus · bggRGjQaUbCoE 与贡献者 | 2.2.1，GPLv3。上游同时致谢 PiliPala 和 PiliPalaX。[原仓库与基线](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/217fb54f51f6764176319bbdedab2a7522d75401) · [PiliPala](https://github.com/guozhigq/pilipala) · [PiliPalaX](https://github.com/orz12/PiliPalaX) | 小屏播放器、返回、音量、中文和 ARM64 原生插件。[词典笔源码](https://github.com/Magniswan/PiliPlus-pen) · [构建配方](tools/build-piliplus.sh) |
| FluffyChat · Christian Kußowski 与 FluffyChat 贡献者 | 2.11.6，代码 AGPL-3.0-or-later。图标、声音、吉祥物及横幅按 REUSE.toml 中的逐项声明使用。[原仓库与基线](https://github.com/krille-chan/fluffychat/tree/6bad490e63759f45a9ca0c08f4689d519abe72a9) · [素材许可](https://github.com/krille-chan/fluffychat/blob/6bad490e63759f45a9ca0c08f4689d519abe72a9/REUSE.toml) | 窄屏登录与聊天界面、文件选择、通知及 SQLCipher。[词典笔源码](https://github.com/Magniswan/FluffyChat-pen) · [原生依赖与许可收集](tools/build-fluffychat-native.sh) |
| LocalSend · LocalSend 贡献者 | v1.19.0，Apache-2.0。[原仓库与基线](https://github.com/localsend/localsend/tree/v1.19.0) | 在原版上应用 GTK 渲染、窗口和通知补丁。window_manager 0.5.2 为 MIT，构建时随插件安装其 LICENSE。[LocalSend 构建](tools/build-localsend-aot.sh) · [窗口插件构建](tools/build-localsend-window.sh) · [插件原仓库](https://github.com/leanflutter/window_manager) |
| YetEaseMusic · Ethan Zou（Gloridust）与贡献者 | v0.2.14，MIT。[原仓库与基线](https://github.com/Gloridust/YetEaseMusic/tree/488ec2d27bea97a421df0114078136a1fe6b66a0) | 构建脚本对锁定提交应用小屏、播放与通知补丁，随包保留原 LICENSE。[构建配方](tools/build-yetease.sh) |

| GNOME Web / Epiphany · GNOME 与 Epiphany 贡献者 | 43.1，GPL-3.0-or-later，保留原版 COPYING 和依赖版权。[原仓库](https://gitlab.gnome.org/GNOME/epiphany) | Flutter 窄屏导航、Orange Mali EGL / GBM 兼容和独立应用分包。[源码与验证范围](apps/epiphany/README.md) · [构建配方](tools/build-epiphany.sh) · [输入锁](apps/epiphany/inputs.sha256) |

## 运行库、输入和素材

- Orange 蓝牙音频使用锁定的 Debian ARM64 PipeWire 0.3.65、WirePlumber 0.4 和 BlueZ 配套库。AAC 插件从 PipeWire 源码与 FDK AAC 2.0.2 构建，LDAC 插件随对应 Debian 包提供。各组件保留原版权和许可，完整输入 URL / SHA-256 写入安装树的 `bluetooth-audio/sources.tsv`，许可保存在 `bluetooth-audio/licenses/`。[构建与输入锁](tools/prepare-bluetooth-audio.py) · [Debian 包锁](tools/bluetooth-packages.tsv)

- Orange 的电池服务使用 Debian Bookworm 的 UPower `0.99.20-2` ARM64 二进制，随包保留 Debian 版权和许可。内核事件适配库用本仓库源码交叉编译。[Debian 对应源码](https://sources.debian.org/src/upower/0.99.20-2/) · [组包脚本](tools/prepare-upower.py) · [事件适配库](tools/upower-kernel-events.c)

- 桌面壳使用 Denial 维护的 Flutter 与 Skia 分支。用于构建应用的 Flutter SDK 为 3.47.9（BSD-3-Clause），具体补丁随应用构建配方走。各自的引擎资源有独立许可。[桌面引擎来源锁](https://github.com/denialwm/denial/blob/0418bb0c4060b495b22e5f7e0ed932202589ba51/prebuilt/flutter-engine/SOURCE_LOCK.json) · [Flutter 应用 SDK](https://github.com/flutter/flutter/tree/c197ca5199e9ee5661e865596c9c07294dfab51c)
- PiliPlus 使用 LiJianying 等维护的 cnativeapi 0.5.10 和 nativeapi-core（MIT），本地调整构建 hook 的 sysroot。弹幕补丁针对 bggRGjQaUbCoE 派生自 Predidit 的 canvas_danmaku，MIT，基线 `435063d`。[nativeapi](https://github.com/libnativeapi/nativeapi) · [nativeapi-core](https://github.com/libnativeapi/nativeapi-core) · [弹幕分支](https://github.com/bggRGjQaUbCoE/canvas_danmaku/tree/435063d093bdc0dde70616a2c30552411c9e13e0) · [弹幕原仓库](https://github.com/Predidit/canvas_danmaku)
- 简化字拼音词典来自 Rime，含 Android Pinyin IME 派生数据，Apache-2.0；生成词表时复制 LICENSE 与 AUTHORS。工作区另有朙月拼音参考数据，其 LGPL 和混合来源详见原项目 AUTHORS。Noto CJK 字体遵循 SIL OFL 1.1。[词表构建](tools/build-keyboard-dictionary.py) · [简化字拼音](https://github.com/rime/rime-pinyin-simp/tree/0c6861ef7420ee780270ca6d993d18d4101049d0) · [朙月拼音](https://github.com/rime/rime-luna-pinyin/tree/84685a7e7793e43278ca29368977b79d74d37a03) · [Noto CJK](https://github.com/notofonts/noto-cjk)
- Linux DMA-BUF 协议 XML 保留 Collabora 的版权及 MIT 声明。媒体栈使用 FFmpeg、mpv 和 Rockchip MPP 分支，构建版本和源地址见配方；Debian 组件随各包的 copyright 文件分发。[Wayland Protocols](https://gitlab.freedesktop.org/wayland/wayland-protocols) · [本地协议文件](amr/protocols/linux-dmabuf-v1.xml) · [媒体源与版本](tools/prepare-pili-rkmpp.py)
- Denial 品牌素材取自 Denial。Trails – Accent 9 Dark 壁纸由 Gixo（GixoXYZ）创作、Denial 项目修改，缩略图沿用 CC BY-SA 4.0。[原壁纸](https://github.com/GixoXYZ/Plasma6Wallpapers/tree/9316bf561cf211b6c0ffcf4528ffb2da393f4350) · [许可](https://creativecommons.org/licenses/by-sa/4.0/)
- Pen Shell 是独立 Flutter/Wayland 桌面原型。相关 RK3562 实验由 Magniswan 维护，其 Falcon 示例沿用 ls-jl 的启动器和 Flutter 官方 Material 3 示例。设备厂商的内核模块、Mali 库和固件使用各自的分发条款。[Pen Shell](https://github.com/Magniswan/pen-shell) · [RK3562 GPU/Flutter](https://github.com/Magniswan/rk3562-gpu-flutter) · [WPE4YDPv2 原仓库](https://github.com/ls-jl/WPE4YDPv2) · [Flutter 示例](https://github.com/flutter/samples/tree/f25adf4529af8b4eb0cd0a29b80a4fee28428c93)

本仓库原创代码和文档采用 GPL-3.0-or-later。补丁中的上游代码、协议、图标和其他第三方文件遵循各自许可，署名与例外以上游对应版本为准。[许可证全文](LICENSE) · [第三方许可文本](LICENSES/)
