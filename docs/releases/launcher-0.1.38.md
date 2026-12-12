# Denial 启动器 0.1.38 发布记录

2026-12-12，按用户要求发布 AMR 和独立诊断服务，跳过真机验收。移除开机提示及固件启动入口检查。协助页由用户手动进入。授权期内凭原码可重复查看已分享的报告，重新采集需另行确认。

- Denial main 源码 ce519175720e9dd00dd143e5c4c98f4128a844c5，目标 falcon-aarch64-glibc，Falcon CLI 1.0.32。工作树构建前已清洁。
- 在线目录从 0.1.34 经过 0.1.36、0.1.37 切换至 0.1.38。桌面 0.1.48 的第 24 个发布块 a8bc18238d592aa81828f6f7a07d9203113aeb724e36437b21654f5c44050516 和镜像配置保持不变。
- [正式包](https://cb.tesbin.top/denial/files/8001779591038452.0_1_38.amr) 与 dist/8001779591038452.0_1_38.amr 一致，2759935 字节，SHA-256 为 6a9dd056045fd7f4069e93ad83211f3ecc058f50864cc4bb510678e6af360c89。
- amr/jsapi.c 编译的原生库 SHA-256 为 9c3b019ca44090a3d009dcb98504345311c06e3858f3b08e309241cb76343a6c，amr/downloader 构建的助手为 82ab54d60b3f6a7ff0902e3ad66f31e5d442535722a1e3321078e45be69b80c1。
- cloudbrowser 上独立 denial-assist 服务从无到部署，现行 assist.py SHA-256 为 b716a21efd69ea3c3e352fd9e8425a0c85ddd54cf857069b8faf2d4997d2d537。未切换 CloudBrowser 业务代码，主进程 PID 1278 保持不变。
- cloudbrowser、rainyun-nat、rainyun-p40-2、rainyun-p40-3 在激活前后分别验证完整下载和 64 字节 Range 206。各节点目录响应、中文更新说明与目标一致。最终 catalog.json SHA-256 为 7e9ac2558c39ec75aaac55299b22bb19c9c535606e6f54356318bb4b83583fed。
- 前端、Go、目录 6 项、协助 5 项、安装管理脚本及 QEMU 包内 ARM64 报告测试通过。公网使用模拟数据验证 4 小时授权、SSH 断开、重连、原期限不变和撤销后拒绝访问。旧服务文件及前一目录已保留，未回滚。证据保存在本地 build/publish-assist-0.1.38/。
- 未提交第三方商店。实机触控、设备 TLS 与回收 MiniApp 后的运行情况未验证。
