# RK3562 词典笔 Denial 兼容性验证

本项目打包 Denial v0.6.9 的官方 ARM64 compositor、Flutter 引擎和桌面资产。
上游提交是 `0418bb0c4060b495b22e5f7e0ed932202589ba51`，对应源代码在相邻的
`../denial` 仓库。加载器和依赖库都来自运行时目录。

词典笔的 Buildroot 固件使用 glibc 2.36，而官方 `deniald` 引用了
`GLIBC_2.39`。探针用 Debian ARM64 glibc 2.41 单独启动 Denial，避免改动固件的
`/lib`、`/usr` 和系统加载器。Denial 和引擎等上游许可证保留在解包后的官方目录。
包内未包含从词典笔提取的 Mali 驱动。

## 构建与验证

`../downloads` 保存两份官方 Denial ARM64 Debian 包、glibc 2.41 Debian 包、
Noto 字体及其许可证，以及前一个 ARM64 测试准备的 `pilot-arm64/inventory.tsv` 和对应包。
构建脚本在解包前校验 Debian 包的 SHA-256。

```sh
sh tools/build.sh
PEN_QEMU_AARCH64=../downloads/qemu-host/usr/bin/qemu-aarch64 sh dist/runtime/tools/probe.sh
tar -czf dist/denial-rk3562-arm64-probe.tar.gz -C dist runtime
```

QEMU 用户态验证通过了依赖解析、官方 `deniald --version` 和官方 Flutter 引擎
`dlopen`。引擎报告 AOT 模式。探针在原生 ARM64 上无需设置 `PEN_QEMU_AARCH64`。
探针不会接管 DRM 或触控。

真机首次接管显示还需验证 Rockchip 的 DRM 原子提交、Mali 的 EGL/GBM 缓冲区、
屏幕的有效区域和方向、触控，以及退出后恢复 Falcon。完成这些检查前，本目录用于验证
官方 Denial 程序及其运行时。

## Falcon AMR

使用 Node 18 和 aiot-vue-cli 1.0.32 生成 Release AMR。构建前需在
dist/delivery/ 准备运行时的 SHA256SUMS、对应源码索引和 Flutter 引擎源码锁定表。
构建会把 Denial、隔离运行时和源码说明一起放进 AMR。

    powershell -ExecutionPolicy Bypass -File tools/build-amr.ps1

产物为 dist/8001779591038452.0_1_1.amr，Falcon 启动页为 index。安装后可在
应用内检查运行环境。试运行先做 DRM 原子提交检查，成功后启动 Denial 桌面 25 秒。
若当前 Falcon 会话占用了显示设备，试运行会退出并显示错误。该版本在 RK3562
Orange 固件上验证了 gzip 解包和 Denial Flutter AOT 引擎加载。桌面出画和触控
仍需验证，当前固件由 Falcon 持有 DRM master。
