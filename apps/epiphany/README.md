# 网页浏览器（测试版）

以 GNOME Web / Epiphany 43.1 为基础的本地 Denial 应用，网页由现有 WebKitGTK 4.1 组件处理。Flutter GTK 3.47.9 提供窄屏地址栏、前进后退、刷新和标签页入口。应用通过独立 `epiphany` 分包安装和移除，浏览器资料保存在会话的 XDG 用户数据目录；不捆绑到桌面启动器，也不替换固件图形库。

## Orange 图形适配

GTK 主窗口使用应用私有的 `gtk-egl` 桥接，EGL 与 Wayland-EGL 两个入口必须来自同一个实现，保证窗口结构及缓冲生命周期一致。网页渲染进程使用私有 `web-egl` 处理 surfaceless EGL 请求。网络和资料迁移子进程也预加载固件的 GBM 兼容提供者，以满足新版 WebKit 的 `gbm_bo_create_with_modifiers2` 等符号，但不加载网页渲染器的 EGL 覆盖。

`inputs.sha256` 锁定原始 Epiphany 源码及 Debian ARM64 输入。`gnome-web.patch`、`native/` 和 `lib/` 是对应改动；随包保留原版及各依赖许可。`tools/build-epiphany.sh` 构建应用，`tools/stage-epiphany.sh` 组装独立分包并追踪真实 ELF 依赖，复用框架已提供的 Flutter、WebKitGTK、Linux 公共库及 Orange GPU 组件。

## 2026-12-09 验证范围

Orange Linux 5.10.160 真机确认 GTK 主窗口和 WebKitWebProcess 使用 Mali-G52；网页脚本回传 JavaScript、localStorage、Canvas 2D、WebGL 像素读回及 history 检查成功；随后 HTTPS 页面加载完成，主资源状态为 200。网页脚本的 WebGL renderer 字符串可能被 WebKit 隐私策略隐藏，硬件判断以原生进程的实际 GL renderer 日志为准。没有通过截图判定界面效果。

应用按测试版上架：当前固件无法创建所需的用户命名空间，未启用 WebKit 网页进程沙箱。网页兼容性、用户触控和键盘体验、密码保存、下载、视频及长时间稳定性仍需分别验收，不把一次页面加载等同于全部网站可用。

检查命令：`sh tools/test-epiphany-renderer.sh` 和 `python3 tools/test-online-install.py dist/online-0.1.47 --app-center`。安装测试覆盖独立入口、应用私有图形桥、单独卸载及重装时保留用户资料；界面触控效果由用户确认。
