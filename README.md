# Denial 词典笔安装管理器

Falcon 启动器负责安装、修复和进入本地 Denial 桌面。桌面内置的 Flutter 应用中心负责管理服务器上架的应用及其依赖。本地设备目录包含 RK3562 Orange V10、Y02 V10 和 [MELON V10 测试配置](docs/devices/rk3562-melon-v10.md)，均使用 aarch64、5.10.160。Y02 在 #18 固件上做过真机测试，其他构建的兼容性见[设备记录](docs/devices/rk3562-y02-v10.md)。同平台新增机型从[设备配置与组包](docs/device-build.md)开始。安装数据位于 `/userdisk/denial`，可在没有网络时启动已匹配的本地桌面。

桌面源自 Doctor Logix 和贡献者开发的 Denial。这里维护词典笔端的 Falcon 安装器、固件接入和应用分包。各项目的原作者、源码基线和许可见[上游项目与署名](UPSTREAMS.md)。[Denial 原仓库](https://github.com/denialwm/denial)

## 日常入口

| 要做的事 | 入口 |
| --- | --- |
| 调整管理器布局、动画、桌面入口 | `amr/src/`，本地桥在 `amr/jsapi.c` |
| 变更安装、恢复、按需下载 | `amr/install-online.sh`、`amr/downloader/` |
| 注册应用、选择设备可用应用 | [应用索引](catalog/apps.json)、[设备配置](catalog/profiles/) |
| 查看各机型已验证的能力和待测项 | [设备适配进度](DEVICE_STATUS.md) |
| 接入新设备或适配新固件 | [新设备适配规范](docs/device-porting.md)、[验收记录模板](docs/device-record.md)、[本地匹配检查](catalog/check_device.py) |
| 复用已有产物、组包和发布 | [设备和增量组包指南](docs/device-releases.md) |
| 开发或移植桌面应用 | [应用移植指南](docs/app-porting.md)、[详细案例](.agents/skills/denial-app-port/SKILL.md) |
| 提交代码、文档或真机结果 | [贡献指南](CONTRIBUTING.md) |
| 排查既有 Orange 硬件、PiliPlus、键盘或音频适配 | [移植历史与实测记录](docs/port-history.md) |

## 构建

在本目录执行。Windows 入口使用项目的 Node 18、Falcon CLI 1.0.32、Falcon JSAPI SDK 与 WSL 工具链。增量组包需要 Python 3.11+；带 Linux 权限或符号链接的新组件应在 Linux 文件系统中准备。

```powershell
# 只生成安装器；沿用现有桌面与应用分包
.\tools\build-amr.ps1 -Target Launcher

# 从与当前 profile 匹配的完整基线组装桌面；$BaseDir 含 release.json 和对应分包
python tools/compose-release.py rk3562-orange-v10 "$BaseDir/release.json" build/composed-orange
```

仅需重建 Orange 桌面基础发行时使用 `tools/build-amr.ps1 -Target Desktop`，它需要已有合成器、壳 AOT、运行时与应用构建输入。默认 `-Target All` 兼容原有入口。AMR 使用 `amr/package.json` 的版本，桌面使用对应设备 profile 的版本。组件使用压缩包 SHA-256 寻址。

首次检出时，将词典笔版 Denial 克隆为本仓库旁的 `denial/`，安装器构建会读取其中的品牌图标。用 `-ToolchainRoot` 指向包含 Node 18.20.8 与 ABI 配置所列交叉编译器的目录，`-Sdk` 指向带 `include/` 的 Falcon JSAPI SDK，`-Distro` 选择已准备的 WSL 发行版。设备厂商 SDK、匹配固件的驱动和完整发布基线需分别准备。目录和分包的夹具测试可从干净的源码检出直接运行。[源码目录](UPSTREAMS.md) · [启动器 ABI](catalog/launcher-abis/falcon-aarch64-glibc.json)

## 在笔上使用

- **AMR 启动器** 首次打开显示「安装框架」。安装后可「进入桌面」。首页检测到新版时显示对应的「更新框架」或「更新启动器」，也可在「更多」手动更新。「修复框架」校验已安装组件，复用缓存，保留应用选择和用户数据。
- **桌面内的「应用中心」** 随桌面基础组件安装。在「应用库」刷新当前机型的服务器目录并安装应用，在「已安装」打开、更新或卸载。安装完成后即可在当前桌面打开应用。
- 应用中心按发布清单自动安装依赖。多个应用使用同一版本的组件时共享本地文件。Home 键从 Denial 返回词典笔。
- Orange 桌面 0.1.46 集成 PipeWire / WirePlumber 蓝牙音频，沿用桌面的音量和输出设备界面。运行库及 AAC / LDAC 插件随基础程序包安装；进入桌面时交接原厂音频服务，并重连进入前的耳机，退出时恢复原厂服务及蓝牙开关状态。[接入与验证记录](docs/bluetooth-audio.md)

0.1.47 目录增加可单独安装和移除的「网页浏览器（测试版）」。它沿用 0.1.46 的 PipeWire 蓝牙链路，浏览器图形兼容库仅随应用安装。[浏览器功能与固件限制](apps/epiphany/README.md)

## 本地验证

```sh
python3 catalog/test_catalog.py
python3 tools/test-compose-release.py
go test ./amr/downloader/*.go
node tools/test-launcher.mjs
python3 tools/test-diagnostic-runtime.py
python3 tools/test-online-install.py dist/online-0.1.27 dist/online-0.1.28
python3 tools/test-online-install.py dist/online-0.1.32 --app-center
```

最后一项在 Linux 下读取真实分包，使用主机传输夹具和 QEMU ARM64 验证 AOT、安装切换、应用移除和重装。物理设备还需验证屏幕、触控、动画和 Home 恢复。历史记录中的版本号、下载链接和设备现场路径按当时日期解读。
