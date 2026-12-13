# 设备、启动器与桌面发布

一个设备 profile 描述一个可精确匹配的固件。一个启动器 ABI 可以服务多个 profile。多个 profile 可以引用字节相同的桌面、应用和依赖包。三者独立决定何时重新编译。

## 接入设备

先在[适配进度](../DEVICE_STATUS.md)登记板型、固件、证据和下一项验证。Linux 真机上可用以下只读命令收集匹配信息；发布记录只摘录对应字段。

```sh
uname -m
uname -r
tr '\0' '\n' < /proc/device-tree/compatible
```

选择板级 compatible、通用屏幕模式和输入能力作为证据。SN、ADB 序列号、SoC UID、机器标识、网络名称、MAC/BSSID 和它们的哈希只在本机处理。需要展示一次输出时，用手工构造的最小样例替代设备原始日志。

1. 采集 `uname -m`、`uname -r` 和设备树 compatible 列表，再核对 Falcon 的进程 ABI、QuickJS 版本、libc、JSAPI 加载和安装根目录权限。记录可用屏幕区域、输入映射及 GPU/音频能力；Orange 的 Mali、编解码插件和 prepare 脚本都有设备约束。
2. 在 `catalog/profiles/<profile>.json` 提供精确的 `arch`、`kernel`、`compatible`、`protocol`、桌面 `version` 和 `launcherAbi`。板级放行脚本用可选的 `prepare` 字段声明（相对仓库根，例如 `catalog/prepare-melon.sh`），缺省为 `catalog/prepare-orange.sh`；脚本必须用 `grep -Fxq <compatible>` 只放行自己的板型，`catalog/test_catalog.py` 会校验这一点。参考 [Orange 配置](../catalog/profiles/rk3562-orange-v10.json)。`baseParts` 是每次选择的基础包，`deviceParts` 枚举需要逐设备确认的程序、驱动与可选硬件组件，`apps` 从 [应用索引](../catalog/apps.json) 选取。服务端要求恰好一个匹配项；同一设备树的通用 SoC 项与板级项也可能同时命中。
3. 同一启动器 ABI 的新 profile 可通过在线匹配立即发现。生成下一份 AMR 时，构建器把该 ABI 对应的全部离线预览收入包内。旧的无清单独立安装仅沿用其已知 Orange 固件匹配规则。
4. 新 ABI 在 `catalog/launcher-abis/` 声明交叉编译器、Go 目标与 ELF 规格，通过 `tools/build-launcher.ps1 -LauncherAbi <id> -ToolchainRoot <dir> -Sdk <sdk>` 构建。核对动态加载器、系统库及 QuickJS 字节码兼容性后做实机加载检查。默认 ARM64 AMR 保留原文件路径，其余 ABI 的同版本文件位于 `dist/launchers/<abi>/`，镜像使用相同相对路径。
5. 用 `python3 catalog/test_catalog.py` 检查目录，用 `python3 tools/test-compose-release.py` 验证组包。参考 Orange 的面板测试可运行 `python3 tools/test-panel-profile.py amr/panel-profile.awk`。在新设备分别记录可见区域与 DRM 时序、四角触控、首次进入桌面、Home 恢复、再次启动和所声明的硬件能力。按实际结果更新进度表，附上固件与组件版本。

## 安装器诊断和更新检查

启动器 0.1.41 在首页分别显示检测到的框架和启动器更新，「更多」中可以手动更新和修复。此版本起，排查问题请使用「远程协助」。下方独立上报和本机报告入口仅适用于旧版。

安装器 0.1.38 移除了启动偏好和固件开机入口检测，支持用户自选授权时长。管理员可在授权期内凭原码重新连接和查看报告，断开不延长授权。

安装器 0.1.37 将首次授权移到配对码生成前，管理员凭码直接查看已分享的报告。

安装器 0.1.36 加入[远程协助和本机适配报告](../assist/README.md)，可设置每次重启后首次打开启动器时显示协助确认页。

安装器 0.1.35 保留首页风格，在「更多」中增加「更新启动器」「更新日志」「空间占用」和「卸载 Denial」。更新启动器通过当前机型目录下载并检查 AMR 的 AppID、ABI、版本、长度和 SHA-256，再交给固件安装接口，成功后重新打开。失败时保留已验证包，重开启动器后显示失败提示，可再次更新。

更新日志内置于 AMR，联网后可同步目录中的 `changelog`，断网时使用最近同步或内置记录。维护 `catalog/changelog.json` 后重新运行 `catalog/make-release.py`，即可更新在线说明，无需改变已封存的桌面发布块；重建启动器时会同步内置记录。

空间按安装目录下实际分配的磁盘块统计，符号链接不向外遍历，硬链接只算一次；同时显示保留数据卸载可释放的估算空间和磁盘剩余空间。卸载清除桌面、应用、旧版本及安装缓存，默认保留 HOME 数据与设置，启动器继续可用。选择「清除数据并卸载」还会在再次确认后清除安装目录内的个人内容，保留少量管理文件以供重装。外部 `DENIAL_PERSIST_DIR` 不统计、不删除，配置了外部个人目录时只允许保留数据卸载。卸载会拒绝挂载点，并先关闭 Denial 自己的 UPower 服务。迁移标记保留，避免清除后的数据再次从旧私有安装目录导入。

打开 0.1.33 起的安装器首页会查询本机适配目录，比较安装器和已装框架版本。桌面快捷入口优先进入已有桌面。点击「上报设备诊断」会发送机型、内核、输入和显示设备、运行版本，以及最近一次桌面与安装任务日志中识别出的事件或错误片段。设备无需已匹配的桌面 profile，但须能运行此 ABI 的安装器。出现问题后可以重新打开安装器上报，提供屏幕显示的诊断编号。

安装器 0.1.34 配合桌面 0.1.45 会记录启动阶段、退出码和监督进程的退出原因。桌面启动时、运行 5 秒后、此后每 30 秒及清理前保存有界诊断快照，重开桌面时保留上次快照和日志。报告包含相关完整错误行、EGL/浏览器日志、进程打开的 GPU 设备和图形库、PulseAudio 默认输出/声卡配置、BlueALSA 路由及 BlueZ 连接状态。每个采集源附带缺失、权限失败、超时或截断状态。上传前过滤凭据、地址和私有路径，每份报告限制在 32 KiB 内。运行快照需要通过新版安装器进入桌面。

控制节点用独立的 SQLite 文件保存报告。管理员可用以下查询按编号读取对应记录。

```sh
sqlite3 -readonly /var/lib/denial-reports/reports.sqlite3 "SELECT datetime(created,'unixepoch'), payload FROM reports WHERE id='诊断编号';"
```

## 用现有组件组装

`tools/compose-release.py PROFILE BASE/release.json OUTPUT` 读取一个架构与协议匹配的完整基础发布。构建器选择本 profile 的基础包、应用及传递依赖，校验复用包的长度和 SHA-256，同文件系统优先使用硬链接。记录匹配旧版 resolver/downloader 的 v1 清单。

更换设备时用 `--part <id>=<dir>` 指向目标的程序及驱动树。只有已经验证原字节可共用的硬件组件才传 `--reuse-device-part <id>`。Orange 的 `prepare-device.sh` 会精确检查板型、内核、驱动和 AOT；为另一块板准备对应实现。更改 CPU 架构从相应架构的基础发布开始。

新增应用可在 Linux 暂存下列结构，`part.json` 和 `tree/` 位于同一目录。

```text
reader/
  part.json
  tree/desktop-apps/opt/reader/reader
  tree/desktop-apps/bin/denial-app-reader
  tree/desktop-apps/usr/share/applications/org.example.Reader.desktop
```

若应用使用现有 Flutter GTK 3.47.9 组件，`part.json` 可写为 `{"requires":["flutter-gtk-3.47.9"]}`，应用包中相应的库和 ICU 数据使用相对符号链接。新组件的描述可写为 `{"component":true,"requires":["linux-arm64-libs"]}`。应用路径、依赖、执行权限及链接目标都在最终安装树内检查。数据相同且多个基础包通过 `shared-links` 引用的文件归入同一 `shared` 池；更换这个池时一起重建引用方。

在设备配置中登记应用并更新桌面版本后执行，例如：

```sh
python3 tools/compose-release.py rk3562-orange-v10 "$BASE/release.json" \
  "$OUT" --part reader=/tmp/reader
```

先在临时目录完成所有校验，再让输出目录可见。重复生成相同内容可以复用已有输出；不同内容需要新的桌面版本或候选目录。管理器先展开到未选中的 release，检查分包、链接与设备准备结果，最后切换 `current`。用户 HOME/XDG 数据和下载缓存独立于该链接。

## 签发与验证

`catalog/make-release.py` 接收选定设备的 release.json、镜像列表、已有发布状态目录和可选的 `--launcher`。每个 profile 有独立的哈希历史；镜像按内容哈希保存共享包。先做本地测试，再对每个目标确认首次安装、旧版本升级、启动退出、应用冷启动和实际硬件功能。新增设备的测试夹具仅保存在测试临时目录。
