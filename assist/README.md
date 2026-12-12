# Denial 远程协助 0.1.39

AMR 首页「远程协助」支持适配报告和远程 shell，无需安装桌面。管理员仅通过服务器 SSH 上的本机 CLI 发起任务；HTTP 没有管理端接口，笔上不监听 SSH 端口。服务与云浏览器的数据库和业务进程分开。

用户选择 15 分钟、1 小时、4 小时、12 小时或 24 小时，默认 1 小时。确认页明确说明：管理员可在授权期内执行任意 shell 命令，无需逐条确认；命令以启动器权限运行，可能读取隐私、修改或删除文件；退出启动器后仍有效，命令及输出上传并保留 90 天。用户点击「同意远程控制并生成配对码」后，先上传筛选后的适配报告，再显示四位配对码。

这是一次会话授权，后续命令和诊断采集均由后台工作进程处理，不再请求单条批准。管理员连接配对码后才可下发任务。服务器从接收报告时计时，断开和重连都不续期。重启设备后不恢复旧授权。旧版客户端及已有旧会话不自动获得 shell 权限，必须用新版重新确认并生成新配对码。新客户端连接旧服务时仍只能分享报告。

## SSH 端命令

仅在所有者 SSH 账户执行，配对码保留前导零。保存 connect 返回的 id，以便关闭后查询 history。

```sh
denial-assist connect 0081
denial-assist list
denial-assist shell ID 'uname -a; id; pwd'
denial-assist history ID
denial-assist shell ID 'printf "second command\n"'
denial-assist request ID hardware
denial-assist request ID logs
denial-assist disconnect 0081
denial-assist connect 0081
denial-assist close ID
```

shell 提交任务并返回编号，history 查询命令、执行状态及结果；同一会话同时只执行一个任务。每条命令使用独立的 `/bin/sh -c`，工作目录为安装根目录；支持管道和重定向，不提供交互式 PTY，也不保留上一条命令的 cd 或环境变量。命令最多 512 个字符，拒绝控制字符和隐藏方向字符。单条最多执行 30 秒；标准输出和错误合并，最多保留 4096 字节及 48 行，超出部分标记截断。exit 保留命令退出码，超时或授权停止为 124。shell 输出未经诊断脱敏，可能包含账号、地址或密钥。

disconnect 取消未完成任务并在下次设备联系时停止命令，保留原配对码和到期时间。connect 恢复会话；已取消命令不重放。close 或笔上「撤销授权」永久结束会话。网络故障时正在执行的命令停止，等待重新连接；若状态停在 running，管理员 disconnect 后 connect 可恢复接收新任务，原命令不重放。每次授权执行由服务器原子认领，丢失确认也不会重复执行同一 shell 任务。

笔上撤销立即删除本地执行凭据并停止当前 shell 进程组，断网时显示「待联网撤销」。服务器收到撤销前，管理员可能仍能读取历史结果；重新进入协助页可重试撤销。到期也会停止当前命令。停止进程不能恢复命令已经修改的文件；主动脱离进程组的程序不属于受控命令的生命周期。

## 运行与部署

- 新版后台工作进程只服务用户确认的会话，不修改固件启动配置。到期、撤销、设备重启或会话关闭后不能用旧凭据执行任务。离开页面和退出启动器不会主动撤销。实际固件是否回收后台进程仍需真机验证。
- 本机报告及审计位于安装根目录 assist/，凭据目录权限 0700。再次使用时清理超过七天或总量超过 10 MiB 的报告。服务器会话结束 90 天后清理。未配对的过期报告直接删除。启动器 0.1.41 移除了单独生成本机报告和上报诊断的入口，用户确认远程协助后仍会分享适配报告。
- 管理员身份依赖服务器 SSH 访问控制，CLI 和数据库保持私有。服务只绑定 127.0.0.1:19176，公网设备接口为 POST /denial/assist/v1，使用现有分发域名的证书链。沿用 denial-assist.service 和 nginx.conf；不新增公网命令入口。
- 先部署新版 assist.py 和 denial-assist，再分发 AMR。SQLite 自动为旧库增加 shell 能力和命令字段，旧会话默认不具备 shell 能力。回滚服务前先关闭新版 shell 会话；保留数据库以维持审计。

## 本地验证

在仓库根目录执行。集成测试使用临时目录、回环 HTTP 和主机构建，不接触生产会话或真实设备。

```sh
node tools/test-launcher.mjs
(cd amr/downloader && GO111MODULE=off go test ./...)
python3 -B assist/test_assist.py -v
python3 -B assist/smoke.py
python3 tools/test-launcher-management.py
```

测试覆盖一次授权后的连续命令、后台采集、退出码、输出截断、认领防重放、本机撤销、管理员断开、到期停止、旧会话隔离及原有诊断功能。物理设备触控、Falcon 后台进程回收与设备 TLS 需要单独验收。
