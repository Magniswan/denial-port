# RK3562 MELON V10（X6 Pro）

[设备配置](../../catalog/profiles/rk3562-melon-v10.json)按 aarch64、Linux 5.10.160 和设备树完整成员 `rockchip,rk3562-melon-v10` 匹配。配置中的 0.1.54 是本地组包版本，尚未发布。

## 来源及适配

[PR #1](https://github.com/Magniswan/denial-port/pull/1) 的作者报告在原分支上验证过 Mali-G52 GLES 3.2、桌面进出、Wi-Fi、触摸和音量键。当前实现使用主线配置生成器，沿用 Orange 用户态 GPU 方案及校验，保留独立的板型检查和会话分包。没有启用 Orange 专属的原厂桌面应用、系统电源、UPower 或传感器接管。

- DSI 480×960，可见区 266×960。默认横屏 90°，可在启动器「更多」或设备工具里修改，下次进入生效。触控回退仅匹配 `fts_ts`。
- Home 与音量键共用 `adc-keys`。每次按键按当前播放设备的实际音量调整 5 个百分点。只有扬声器按键产生的值在退出时写回固件。
- 原厂 Weston 退出后释放 DRM。恢复进程负责重启它。保留原厂 BlueALSA 进程，蓝牙音频共存需真机确认。

## 构建及验收

按[设备构建说明](../device-build.md)重建含新板型的合成器，使用以下命令生成本地候选。

```sh
python3 tools/build-device.py rk3562-melon-v10 dist/online-0.1.53/release.json \
  build/device/melon --compositor build/device/deniald --reuse-rk-codecs
python3 tools/test-online-install.py build/device/melon
```

本地已用 0.1.53 基础包组包。模拟安装通过 QEMU AOT 加载、GPU 归档校验、可选应用安装和移除、重装及用户数据保留检查。模拟测试没有运行物理显示和触摸设备。

真机需核对驱动哈希和实际渲染器、四角点击、连续音量键及静音、蓝牙切换、Wi-Fi、相机、休眠唤醒、Home 返回、异常恢复与二次进入。原分支曾出现触控 tracking ID 重复告警，需观察是否丢触点。
