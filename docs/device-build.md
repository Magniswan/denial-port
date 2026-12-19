# 用设备配置构建 Denial 桌面

适用于已验证的 Falcon aarch64 glibc 运行环境和 RK3562 驱动方案。组包和启动都以本机的板型为准。安装、发布及真机验收分开记录。

## 同平台增加一款笔

1. 按[适配规范](device-porting.md)采集架构、uname -r、uname -v、完整设备树、按键和驱动信息。在 catalog/profiles 复制最接近的 JSON，文件名与 profile 一致。修改板级 compatible，保留精确内核版本。初始 apps 设为空，验证后再逐项开放。
2. 修改 hardware 字段并检查 baseParts 和 deviceParts。将驱动方案设为 orange 或 y02 表示该固件已验证可采用对应的驱动、探测及清理逻辑。内核模块、驱动 ABI、按键链、音频服务或面板协议发生变化时先单独适配，不能仅凭相同 SoC 复用。未知值会在构建时被拒绝。
3. 本地执行匹配检查。服务端 v1 使用架构、内核发布号、协议和设备树精确成员。kernelBuild 是新版下载器和桌面在本机执行的附加检查，不能用于区分两个除此以外完全相同的 profile。
4. 用下方命令构建。脚本从配置生成 Shell 参数和 C++ 头文件。合成器在编译期读取启用会话认证的板型列表。加入新板后重建一次公共合成器。已有驱动后端不需要给每款板再写一个构建脚本。离线预览变动时重建 AMR。
5. 用[设备记录](device-record.md)分别记录本地、QEMU 和真机结果。新板先验证显示接管、首次点击、按键、亮灭屏、音量恢复、原系统恢复和二次进入。系统电源、传感器和电池服务未验证时关闭对应开关。

| 配置 | 含义 |
| --- | --- |
| gpu | 对应 gpu-orange 或 gpu-y02 分包，同时决定准备脚本、驱动装卸和验证方式。gpu-y02 校验九个文件的哈希和四个模块的 vermagic。仅 Y02 V10 的 5.10.160 配置可省略 kernelBuild，其他复用该驱动的板型仍需指定完整构建号 |
| home、power、powerName | Home 输入名及 by-path 名、电源 by-path 名和输入设备名 |
| wifi、volume | bes2600 或 generic，firmware 或 none。音量曲线还需固件文件哈希匹配 |
| systemPower、upower、sensorSysfs | 分别开放系统关机重启、随包电池服务、固件传感器节点接管 |
| sessionAuth、hynitronWake、ondemand | 会话密码、特定触控唤醒恢复和 CPU 调频切换 |
| weston、volumeKeys | 默认关闭。前者允许交接固件 Weston，后者从 Home 设备读取音量键，要求 volume 为 firmware |
| touchName、orientation | 触控路径缺失时按输入设备名精确匹配，默认不回退。方向可选 portrait、firmware、90 或 270，默认 portrait，用户 hardware.conf 优先 |
| keepBluealsa | 默认关闭。打开后保留原厂蓝牙音频服务，不能与 customBluealsa 同时启用 |
| customBluealsa、aacRate | 允许已验证的定制 BlueALSA 进程链，AAC 采样率选 0、44100 或 48000。0 沿用默认协商 |

## 构建

工作目录为 denial-port。使用原生 Linux 临时目录，不能把 TMPDIR 指向无权限元数据的 Windows 挂载目录。需要 ARM64 交叉编译器、已准备的合成器工具链和 Go 1.25.5。构建 gzip 需要 Python 3.12 或更新，双格式使用 Python 3.14 或更新。两台不同构建主机可以共享下列输出。

```sh
python3 catalog/check_device.py aarch64 5.10.160 rockchip,rk3562-y02-v10 rockchip,rk3562 \
  --expect rk3562-y02-v10

mkdir -p build/device/arm
DENIAL_COMPOSITOR_OUT="$PWD/build/device/deniald" sh tools/build-compositor-local.sh
sh tools/build-fetch.sh build/device/arm arm64

python3 tools/build-device.py rk3562-orange-v10 dist/online-0.1.50/release.json \
  build/device/orange --compositor build/device/deniald --fetch-dir build/device/arm --zstd
python3 tools/build-device.py rk3562-y02-v10 build/device/orange/release.json \
  build/device/y02 --compositor build/device/deniald --fetch-dir build/device/arm \
  --gpu build/y02/gpu.tar --reuse-rk-codecs --zstd
```

旧版单体 program 和新版拆分基线均可作为输入。基线清单旁需有对应归档。Y02 构建需要九个已锁定的 GPU 文件，来源及兼容范围见[设备记录](devices/rk3562-y02-v10.md)。跨板复用 PiliPlus 的三个 RK3562 用户态库时显式传入 --reuse-rk-codecs，工具检查文件集合和 ELF 架构，仍需真机检查实际解码。现有启动器构建命令为 PowerShell 下的 `./tools/build-launcher.ps1`。

只修改脚本或配置时复用已有合成器和下载器，对相同基线重新运行对应的 build-device.py 命令。相同内容按哈希复用，不覆盖已封存的版本。只换应用可用 [compose-release.py](device-releases.md) 的 --part 配合 --zstd。切换硬件时还需检查编解码器等可选应用依赖。

## 分发与验收

- program 放顶层脚本、预览配置和校验清单。device-session 放显示监督器、机型参数及驱动校验材料。其余大文件分为 compositor、shell-aot、bluetooth-audio、app-center、desktop-tools。分包拥有各自的文件，最终安装路径保持不变。
- gzip 的哈希仍是安装缓存标识。启用 --zstd 时，较大的分包可有另一份 .tar.zst，独立记录长度和哈希。镜像需同时部署两种归档。旧客户端取 gzip，新客户端在镜像取不到有效 Zstandard 文件时回退 gzip。安装器仍会检查解包后的文件。双格式增大镜像存储，首装下载只需要其一。
- 去重仅限指定目录内内容和权限一致的静态资源，保留中文字体、Lavapipe 和软件回退。剔除 Broadcom、Freedreno、Radeon Vulkan 驱动和各自的 ICD 清单。
- 0.1.51 本地候选的基础下载量如下。单位为 MiB，不包括启动器和可选应用。第一次从旧分包升级时需要重取变化的基础包。

| 板型 | 0.1.50 gzip | 0.1.51 gzip | 0.1.51 优先 Zstandard |
| --- | ---: | ---: | ---: |
| Orange V10 | 279.68 | 257.28 | 220.44 |
| Y02 V10 | 271.79 | 249.02 | 213.52 |

本地验证使用 ARM64 QEMU、Linux tar 及本地传输夹具。TEST_ZSTD 指向同一构建脚本生成的主机下载器。省略该环境变量可测试 gzip。真实 BusyBox、硬件和公网上的分发另行验收。

```sh
python3 -m unittest discover -s catalog
python3 tools/test-compose-release.py
python3 tools/test-device-parts.py dist/8001779591038452.0_1_43.amr build/device/orange build/device/y02
mkdir -p build/device/host
sh tools/build-fetch.sh build/device/host amd64
TEST_ZSTD="$PWD/build/device/host/denial-fetch" python3 tools/test-online-install.py build/device/orange --app-center
TEST_ZSTD="$PWD/build/device/host/denial-fetch" python3 tools/test-online-install.py build/device/y02 --app-center
python3 tools/test-online-install.py dist/online-0.1.50 build/device/orange
```
