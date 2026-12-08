# 开发和移植桌面应用

Denial 桌面应用是本地 Wayland 客户端。Falcon AMR 负责安装和启动桌面，桌面应用中心依据设备 profile 安装应用分包。首次接入可以用一个只依赖基础库的 Linux 程序跑通安装、启动和移除。现有 Flutter 案例见 [PiliPlus 构建脚本](../tools/build-piliplus.sh)，Rust 与 Flutter 混合构建见 [YetEaseMusic](../tools/build-yetease.sh)。

## 选定源码和目标

在移植说明中写明应用用途、原作者或组织、原仓库、用于构建的 tag 或完整提交、许可证和本次改动。新开发的应用写明自身仓库与许可。对私有插件、字体、图标、词库和媒体依赖单独保留版权声明；需要提供对应源码的组件，把补丁、锁文件和构建方式一起交付。[上游与许可](../UPSTREAMS.md)

从目标 profile 取得架构和 ABI。记录 sysroot、ELF 解释器、libc、工具链及 SDK 版本。对 Flutter 还要匹配 AOT、引擎与 ICU；用目标引擎加载一次 AOT，再考虑共享组件。GTK、Rust 或其他原生应用要核对 runner、插件、动态加载的库及辅助进程。带可选依赖时记录触发该依赖的操作。[Orange 配置](../catalog/profiles/rk3562-orange-v10.json)

准备对应源码归档时，先把新增源码和许可文件加入 Git 索引并核对清单。`tools/package-launcher-source.py` 按索引选取路径，归档工作树中的实际内容。每次采集的现场日志、设备标识和截图放在构建目录之外的私有位置，或仓库已忽略的 `build/` 中。

LocalSend 可将上游 `v1.19.0` 检出为 `build/localsend-1.19.0/`，构建脚本从中取源码。YetEaseMusic 使用同级 `../yeteasemusic/` 仓库中的锁定提交。PiliPlus 使用 Linux 暂存目录 `/opt/pen-mobile-build/piliplus/`，SDK、sysroot 分别放在同级的 `flutter/`、`sysroot/`；如需代理，使用构建环境自己的 HTTP(S) 代理变量。

## 注册应用并组包

1. 选择稳定的小写 ID，在 `catalog/apps.json` 登记 `part`、显示用的 `title` 和安装根目录内的相对 `executable`。应用中心检查这个可执行文件判断安装状态。在目标 profile 的 `apps` 中加入同一 ID。[应用目录](../catalog/apps.json)
2. 在 Linux 文件系统准备下列目录。包装脚本从 `$DENIAL_PORT_DESKTOP/opt/reader` 定位程序并转交参数。桌面文件的 `Exec` 和 `TryExec` 填 `denial-app-reader`；图标按 freedesktop 布局安装，使用与 `Icon` 相同的名称。给程序和包装脚本设置执行位。

   ```text
   reader/
     part.json
     tree/desktop-apps/opt/reader/reader
     tree/desktop-apps/bin/denial-app-reader
     tree/desktop-apps/usr/share/applications/org.example.Reader.desktop
   ```

3. 仅声明实际需要的组件，如 `{"requires":["flutter-gtk-3.47.9"]}`。保持 SONAME、相对链接和文件权限，确保安装路径只有一个分包负责。复用已拆分的旧包时带上与 `tree/` 同级的 `shared-links`。用户配置、下载和数据库放在会话 HOME/XDG 目录。
4. 以一个架构和协议匹配的完整发布为基线。以下在仓库根目录运行，`BASE` 指向已有分包和 `release.json` 的目录，`PART` 指向上面的 `reader`。先登记应用、选定新桌面版本，再组装到新的输出目录。[组包规则](device-releases.md)

   ```sh
   python3 tools/compose-release.py rk3562-orange-v10 "$BASE/release.json" "$OUT" --part "reader=$PART"
   ```

## 交互及验收

| 项目 | 验证操作与 PR 记录 |
| --- | --- |
| 窗口和输入 | 在 266×960 和 960×266 检查主要操作、对话框、中文字体、键盘弹出与取消、触控返回。切到后台再回来，验证拖动或长按能释放。 |
| 安装生命周期 | 从应用中心安装，从桌面图标冷启动，记录进程、首帧和一项端到端功能。覆盖旧版升级、卸载重装、第二次启动及用户数据保留。 |
| 图形与媒体 | 在实际运行环境记录 renderer。视频分别记录点播和直播、音频输出和定位；文件应用收发真实测试文件；聊天应用收发测试消息和附件。仅填写应用涉及的通路。 |
| 现场证据 | 写清 profile、固件、应用提交、构建方式、运行版本、复现步骤和观察结果。主机构建、QEMU 和真机分别填写；缺少设备时给出待复测步骤。 |

完成改动后运行 `python3 catalog/test_catalog.py` 和 `python3 tools/test-compose-release.py`。提交真实分包时可在 Linux 上对组装结果运行 `python3 tools/test-online-install.py "$OUT" --app-center`；该测试使用项目的完整应用中心基线、对应宿主工具及 QEMU，单一应用的最小夹具可用前两条命令验证。提交入口见[贡献指南](../CONTRIBUTING.md)。
