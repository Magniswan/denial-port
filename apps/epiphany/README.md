# 网页浏览器（测试版）

[独立浏览器仓库](https://github.com/Magniswan/epiphany-pen/tree/pen) 从 [GNOME Web 43.1](https://gitlab.gnome.org/GNOME/epiphany/-/tree/43.1) 分支开发，保留上游提交历史。浏览器移植代码按 [GPL-3.0-or-later](../../LICENSE) 发布，第三方材料沿用各自许可。本目录保留 Denial 发布所使用的补丁、界面与组包入口。

以 GNOME Web / Epiphany 43.1 为基础的本地 Denial 应用，网页由现有 WebKitGTK 4.1 组件处理。Flutter GTK 3.47.9 提供小屏导航和工具菜单。应用通过独立 `epiphany` 分包安装和移除，浏览器资料保存在会话的 XDG 用户数据目录。

## 使用浏览器

点地址栏右侧的 **⋮** 打开菜单。竖屏时按钮在地址栏下方。菜单展开时使用整个窗口，收起后竖屏工具栏高 96 像素，横屏高 50 像素。

- **书签和历史**沿用 GNOME Web 的资料。历史按最近访问排序，每次显示最多 300 条匹配结果。可以搜索、逐条删除，或确认后清空全部历史。
- **标签页**按钮显示当前数量。点列表中的标题切换，点叉关闭。可恢复最近关闭的普通标签页。网页缩放范围为 30% 到 300%，点百分比恢复 100%。
- **页内查找**支持前后跳转。阅读模式在网页支持时可用。静音只影响当前标签页。下载列表显示本次会话的任务、进度和保存路径，可取消正在进行的下载。
- **设置**可选择搜索引擎、将当前页设为主页、请求手机版网站、切换标签恢复策略、管理弹窗和跟踪防护。手机版使用移动 WebKit 的浏览器标识，设置后重新加载网页生效。已有自定义标识时保留原设置。高级设置打开 GNOME Web 的原生偏好窗口。
- **无痕窗口**使用 Epiphany 的临时浏览数据。下载的文件会保留。无痕浏览不能提供网页进程沙箱。当前 Orange 固件不支持所需的用户命名空间。

## 本地回归

在 `apps/epiphany/` 使用构建所用的 Flutter SDK 执行 `flutter pub get --offline --enforce-lockfile`、`dart analyze lib test` 和 `flutter test --no-pub`。组件测试模拟原生消息通道。实际网页、文件保存、数据库和进程行为需要另外运行 ARM64 程序验证。

从项目根目录执行 `bash tools/build-epiphany.sh` 后，用 `bash tools/stage-epiphany.sh /tmp/epiphany-part` 创建全新的分包目录。组包要在能保留 Unix 权限和相对链接的 Linux 文件系统上执行。WSL 下直接把组包输出写到 Windows 挂载盘可能导致文件权限全部变成 0777。以 0.1.48 为基线的构建示例

```sh
python3 tools/compose-release.py rk3562-orange-v10 dist/online-0.1.48/release.json /tmp/online-0.1.49 --part epiphany=/tmp/epiphany-part
python3 tools/test-online-install.py /tmp/online-0.1.49 --app-center
```

## Orange 图形适配

GTK 主窗口使用应用私有的 `gtk-egl` 桥接，EGL 与 Wayland-EGL 两个入口必须来自同一个实现，保证窗口结构及缓冲生命周期一致。网页渲染进程使用私有 `web-egl` 处理 surfaceless EGL 请求。网络和资料迁移子进程也预加载固件的 GBM 兼容提供者，以满足新版 WebKit 的 `gbm_bo_create_with_modifiers2` 等符号，但不加载网页渲染器的 EGL 覆盖。

`inputs.sha256` 锁定原始 Epiphany 源码及 Debian ARM64 输入。`gnome-web.patch`、`native/` 和 `lib/` 是对应改动；随包保留原版及各依赖许可。`tools/build-epiphany.sh` 构建应用，`tools/stage-epiphany.sh` 组装独立分包并追踪真实 ELF 依赖，复用框架已提供的 Flutter、WebKitGTK、Linux 公共库及 Orange GPU 组件。

## 2026-12-09 验证范围

Orange Linux 5.10.160 真机确认 GTK 主窗口和 WebKitWebProcess 使用 Mali-G52；网页脚本回传 JavaScript、localStorage、Canvas 2D、WebGL 像素读回及 history 检查成功；随后 HTTPS 页面加载完成，主资源状态为 200。网页脚本的 WebGL renderer 字符串可能被 WebKit 隐私策略隐藏，硬件判断以原生进程的实际 GL renderer 日志为准。没有通过截图判定界面效果。

应用按测试版上架：当前固件无法创建所需的用户命名空间，未启用 WebKit 网页进程沙箱。网页兼容性、用户触控和键盘体验、密码保存、下载、视频及长时间稳定性仍需分别验收，不把一次页面加载等同于全部网站可用。

检查命令：`sh tools/test-epiphany-renderer.sh` 和 `python3 tools/test-online-install.py dist/online-0.1.47 --app-center`。安装测试覆盖独立入口、应用私有图形桥、单独卸载及重装时保留用户资料；界面触控效果由用户确认。
