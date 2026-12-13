# 原厂桌面

在已安装 Denial 的 RK3562 Orange V10 上，把笔内 Falcon 4.8.6 的整个首页作为一个 Wayland 应用打开。点「原厂桌面」启动，从左侧或右侧向内滑返回，也可以点页面自己的返回按钮。底边上划使用 Denial 原有的导航和多任务操作。没有悬浮键。只支持启动脚本中校验过的 libfalcon 和触摸设备。

## 应用中心

Orange 桌面 0.1.53 起可选安装「原厂桌面（测试版）」。应用沿用系统账号、数据与外设，卸载只移除适配程序。首次安装及每次打开都校验笔内固件。独立安装与商店安装使用不同路径，已存在的独立入口不会被覆盖。

构建时运行 `sh tools/stage-stock-miniapp.sh "$part"`，将该目录作为 stock-miniapp 传给 compose-release.py。分包仅包含窗口、适配库、启动脚本、桌面入口和图标。运行日志位于 /userdisk/denial/run/stock-window.log。

## 本地构建与安装

在本目录运行。构建复用 denial-port 的 ARM64 工具链、sysroot、wayland-scanner 和 dist/runtime。安装时仅连接一支目标笔。

```powershell
wsl.exe -d QtBuild-24.04 -e bash build.sh
wsl.exe -e bash install.sh
```

安装器写入 /userdisk/denial/stock-miniapp 和 /userdisk/denial/data/applications/pen.stock.desktop。重进 Denial 即可刷新图标。卸载时先在多任务关闭窗口，移除该入口和独立目录。无需替换系统的 miniapp、原厂 AMR 或 Denial 发布目录。

## 手势所需的合成器

应用安装脚本仅更新窗口和适配库。要让底边和侧边跟随原厂横屏，需要配套的 deniald。对应代码在 denial/compositor 的 wayland_frontend/minimized.rs 和 flutter_event_loop/output_apply.rs。原厂桌面在前台时固定横屏，拉下通知栏仍沿用下面的应用方向。自动旋转开启时，退出应用会保持横屏，直到传感器上报新的稳定方向。平放后重新拿起笔，即使握持方向与打开应用前相同，自动旋转也会生效。若用户原本手动锁定方向，退出后尊重该设置。整个过程不写入系统方向锁。旧合成器仍会按 Denial 当前朝向识别手势。

在 denial-port 目录运行 `wsl.exe -d QtBuild-24.04 -e sh tools/build-compositor-local.sh` 生成候选合成器。真机验收时先让 Denial 处于竖屏，从桌面打开原厂桌面，检查日志出现 960×266。分别打开查词页，从左右边缘向内滑动，应各收到一次 STOCK back 并退回首页。从顶部拉出并收起通知栏，再从底边上划打开多任务，确认原厂页面未收到返回键。关闭应用后桌面应保持横屏，确认自动旋转开关未改变。再次转动设备后，桌面应跟随新的传感器方向。另测一次平放时打开和关闭应用，等一秒后竖直拿起笔，桌面应恢复竖屏。

## 工作方式与限制

- 外层程序使用 Denial 运行库。子进程单独启动设备上的 /usr/bin/miniapp，使用原厂库和数据。子进程退出时清理共享帧。遇到原厂段错误或中止信号，已出图的窗口最多重启子进程一次，未保存的页面状态可能丢失。
- 固定原厂物理方向。用 wl_output 的旋转抵消 Denial 桌面旋转。显示取 480×960 的第 107 至 372 列（从零计数），触摸起点为 113。适配库仅为该子进程加载，不申请物理扫描输出。每次只转发一个触点。
- 云浏览器 device/src/services/system-gestures.js 在单个 Falcon 页面设置 setSupportTopPanel 和 setSupportBack。本应用跨多个 AMR，在当前进程内让 GreenUI 的 TopSwipeGesture 和 LeftSwipeBackGesture 放弃识别。保留页面内按钮和翻页。Denial 识别两侧手势并发送 KEY_BACK，窗口通过独立的 eventfd 转交一次 JQuick 返回键按下和释放。单独进入原厂系统时不改变这些行为。
- 原厂 JS 和业务插件的回调可能在页面关闭后执行。使用 RTLD_NODELETE 让这两类模块保持映射，直到关闭窗口。多开原厂应用可能增加内存占用。窗口共用原厂账户、设置、外设和服务，不提供数据隔离。音频、扫描头、摄像头、原厂系统设置以及其他机型未全面验证。
- stock-window.log 只保留窗口配置、首帧及退出状态。真机复测建议从图标打开首页，翻页进入单词本，试下拉和侧滑，点原厂箭头返回，打开多任务再恢复，观察两分钟以上，确认进程没有重启。

## 主机测试

在构建环境的本目录运行以下命令，检查四向坐标变换、右下角触摸、取消与返回键。

```sh
out=../../build/stock-miniapp
cc -std=gnu11 -O2 -I$out/include -I$out test-window.c $out/xdg-shell.c -l:libwayland-client.so.0 -o $out/test-window
$out/test-window
```
