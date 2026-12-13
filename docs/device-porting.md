# Denial 新设备适配规范

适用于新板型、同名不同硬件的机型，以及已有设备的固件升级。每次先复制[验收记录模板](device-record.md)到 PR、issue 或 `docs/devices/<profile>.md`，在[设备适配进度](../DEVICE_STATUS.md)登记一行并链接记录。只有资料也可以提交。命令均从 `denial-port/` 执行。

| 顺序 | 这一阶段要回答的问题 | 交付物 |
| --- | --- | --- |
| 1. 识别 | 能否唯一识别这批固件？ | 脱敏硬件信息、匹配结果、与已支持固件的差异 |
| 2. 启动器 | 已有 AMR 能否加载并安装？ | ABI 选择、JSAPI 实测、可用安装路径 |
| 3. 桌面 | 哪些包能复用，哪些要改？ | profile、逐包决定、目标程序和驱动、候选清单 |
| 4. 真机 | 能否稳定进入、使用并回到原系统？ | 基础项、选配项各自的结果及失败复现步骤 |
| 5. 发布 | 用户实际能拿到哪个版本？ | 版本、镜像校验、恢复方案和进度表 |

## 1. 先确认固件身份

在目标 Linux 系统只读采集以下信息。另记商品名、板型、固件版本、SoC、内存和安装分区可用空间。保存完整内核后缀，以及设备树中每一条 compatible。

```sh
uname -m
uname -r
tr '\000' '\n' < /proc/device-tree/compatible
```

下面的只读命令可辅助定位面板、输入和音频设备。关注已连接接口的模式和输入设备名称。节点缺失或无权读取时记录原因，后续再验证实际能力。

```sh
for status in /sys/class/drm/card*-*/status; do
    [ -r "$status" ] && [ "$(cat "$status")" = connected ] || continue
    echo "${status%/*}"
    head -n 1 "${status%/*}/modes"
done
for name in /sys/class/input/event*/device/name; do
    [ -r "$name" ] && echo "$name $(cat "$name")"
done
[ ! -r /proc/asound/cards ] || cat /proc/asound/cards
```

仅提交板级公共参数和最少的脱敏结果。SN、ADB 序列号、UID、machine-id、网络名称、地址、凭据、单机标识的哈希及原始报告留在本机。详见[贡献指南](../CONTRIBUTING.md)。

在开发机上用[本地检查工具](../catalog/check_device.py)核对目录。下面是 Orange 的示例输入，每条 compatible 单独传一个参数，保留字符串里的逗号。首次调查可省略 `--expect`。

```sh
python3 catalog/check_device.py aarch64 5.10.160 rockchip,rk3562-orange-v10 rockchip,rk3562 --expect rk3562-orange-v10
```

| 结果 | 下一步 |
| --- | --- |
| 唯一命中 | 对照已知固件复核进程 ABI、面板、按键、驱动与恢复流程。全部兼容可沿用原 profile，补该固件的验收记录。 |
| 无匹配 | 核对原始字段。新内核或新板型需要单独的精确匹配配置，保留旧固件的支持。 |
| 命中错误或多项 | 排查通用 SoC 项与板级项重叠。修正后同时复测新旧设备的完整列表。 |
| 两种不兼容固件提供相同匹配信息 | 先解决识别问题。可由同一程序可靠探测的差异在运行时分支处理，否则先扩展识别协议，暂停向这组设备分发冲突的包。 |

从 0.1.43 起，启动器还会在下载前对有 `kernelBuild` 的设备核对完整 `uname -v`，本地检查时加 `--kernel-build`。该字段不参与服务端消歧。

协议 v1 只用 `arch`、`kernel`、`protocol` 和 compatible 列表中的精确成员匹配。商品名、固件版本号和 `launcherAbi` 不参与消歧。[服务端](../catalog/server.py)在零命中或多命中时返回 409。工具复用该逻辑，只查检出的配置，无法证明线上已发布或硬件兼容。

## 2. 单独判断 Falcon 启动器能否复用

- 核对 miniapp 进程的 ELF 位数、机器类型、动态加载器和 libc，确认 QuickJS 字节码版本及 BigNum 配置与 [AMR 配置](../amr/package.json)兼容。64 位内核也要单独确认用户态。
- 在笔上打开 AMR，确认页面可操作、JSAPI 可加载、下载器可执行、安装目录可写且可执行。核算现有安装、缓存和候选解包同时占用的空间。
- 兼容已有 ABI 时，可沿用旧 AMR 查询已上线的新 profile。重建时才会把该 ABI 的新预览写入 AMR。旧版无清单安装的识别仅限原有 Orange 条件。
- 新 ABI 在 [launcher-abis](../catalog/launcher-abis/) 声明 `kernelArches`、`installRoot`、`compiler`、`goarch`、`elfClass`、`elfMachine`。用 `tools/build-launcher.ps1 -LauncherAbi <id> -ToolchainRoot <dir> -Sdk <sdk>` 构建，检查 JSAPI 和下载器两个 ELF，再实测加载与更新。非默认 ABI 的包位于 `dist/launchers/<abi>/`。

## 3. 准备最小桌面，再增加应用

同平台优先使用[配置驱动的构建流程](device-build.md)，从已验证的驱动方案开始。

按 [Orange 示例](../catalog/profiles/rk3562-orange-v10.json)和[校验代码](../catalog/profile_catalog.py)填写 `catalog/profiles/<profile>.json`。文件名与 `profile` 一致，填写准确的身份字段、`protocol: 1`、`launcherAbi` 和桌面 `version`。加入后重跑第 1 步并指定 `--expect`。

- `baseParts` 以 `shared` 开头并包含 `program`。`deviceParts` 包含 `program`，列出 GPU、编解码器等需单独确认的包，包括应用间接依赖的硬件组件，排除 `shared`。
- `apps` 初期可为空。逐项检查[应用索引](../catalog/apps.json)、可执行入口、依赖、Flutter 引擎与 AOT、插件、字体和实际渲染路径，再选择本机支持的应用。
- 选择同架构、同协议的完整基线。跨目标组包时，源和目标 `deviceParts` 中实际选中的每一项都要提供新树或记录原包复用依据。按[增量组包指南](device-releases.md#用现有组件组装)生成候选。跨架构需先准备对应的系统库、运行时、引擎、AOT 和应用。

### 必查的机型相关代码

| 位置 | 需要核实或修改的内容 |
| --- | --- |
| [桌面构建](../tools/build-amr.ps1)、[程序打包](../tools/package-program.py) | 全量构建准备 Orange 基线，随后使用 `tools/build-device.py` 生成选定板型的程序和驱动。更换启动器 ABI 不会自动切换桌面目标。 |
| [安装流程](../amr/install-online.sh)、[Orange 准备脚本](../catalog/prepare-orange.sh) | `program` 提供 `prepare-device.sh`、`run-denial.sh`，`device-session` 提供 `display-session` 和硬件参数。切换 `current` 前核对固件、驱动完整性、引擎和 AOT。错板或校验失败时保留原安装。 |
| [会话监督](../amr/display-session.cpp) | 监督器按生成的头文件检查板型、内核、权限、miniapp 父进程链、显示锁、Home、电源、背光和触控唤醒节点。为目标实现接管和恢复，保留不匹配时拒绝接管的保护。 |
| [启动脚本](../amr/run-denial.sh)、[面板解析](../amr/panel-profile.awk)、[触控](../amr/touch-runtime.sh) | 分别记录 DRM 接口与扫描模式、可见区域及偏移、触控原始范围与校准、传感器轴向。核对固件配置格式和实际解析输出。Orange 扫描 480×960、可见 266×960，仅供对照。 |
| [硬件](../amr/pen-hardware.sh)、[桌面运行时](../amr/desktop-runtime.sh)、[应用启动](../amr/desktop-app.sh) | 核对加载器、库路径、GPU 节点、内核模块及用户态库。分别检查合成器、设置和应用实际 renderer。 |
| [电源](../amr/pen-system.sh)、[Wi-Fi](../amr/pen-wifi.sh)、[音频](../amr/audio-runtime.sh)、[PipeWire](../amr/pipewire-runtime.sh)、[蓝牙](../amr/bluetooth-runtime.sh) | 核对固件服务、接口、混音器和控制权限，明确进入前状态、接管顺序及退出恢复。缺少硬件或服务时禁用对应入口并说明范围。 |

优先复用固件配置或硬件探测。调试可用 `run-denial.sh` 允许的 `hardware.conf` 字段。交付前在无本机临时覆盖的环境复测，确保新装用户能得到相同行为。

## 4. 从主机检查到真机验收

```sh
python3 catalog/test_catalog.py
python3 tools/test-compose-release.py
node tools/test-launcher.mjs
python3 tools/test-panel-profile.py amr/panel-profile.awk
```

最后一项需 awk。为新目标补充脱敏或构造的匹配、错误内核、冲突和面板边界用例。现有 `tools/test-online-install.py` 使用 Orange 身份、准备脚本和 ARM64 QEMU。要记录新板的模拟结果，先增加对应测试输入和断言，保留 Orange 回归。

**真机先验证退出和恢复。** 确认有返回原厂系统的办法后，在测试设备按[验收表](device-record.md)逐项执行。先测最小安装、进出桌面和异常恢复，再测交互、硬件和应用。失败时记下首先失败的阶段、退出码和必要日志。`DENIAL_SESSION_RESTORED` 仅表明恢复流程执行过，仍需检查此前的退出原因和原系统实际响应。

基础项全部在该固件通过，才把基础桌面标为真机通过。选配功能和每个应用单独标记。首次发布没有可升级版本时注明原因，下一次更新补测。不能唯一识别、无法安全退出或失败会损坏已有安装时，保留候选并记录阻塞，不向目标用户开放安装。

## 5. 发布与追踪

按[签发与验证](device-releases.md#签发与验证)维护每个 profile 的版本历史。发布后逐个镜像检查新旧机型解析、AMR 与分包长度、SHA-256、Range 下载和来源归档。记录可恢复版本，已封存的内容需要回退时沿版本链签发新版本。在[进度表](../DEVICE_STATUS.md)分别写明仓库配置、线上版本、真机实测版本和下一项操作。
