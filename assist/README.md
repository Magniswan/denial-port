# Denial 远程协助 0.1.37

仅支持固定的只读诊断。管理员在云浏览器服务器本机通过 SSH 使用 CLI。笔上没有 SSH 监听、命令解释器入口或远程写配置功能。服务与云浏览器的数据库和业务进程分开。

## 使用范围

首页的「远程协助」无需安装桌面。管理员请求 hardware（硬件和驱动）、logs（错误摘要）或 report（合并报告与近期诊断快照）。「更多 → 生成本机适配报告」可离线使用，文件在安装根目录的 assist/audit-*-local.json。原有的「上报诊断」仍走单独的诊断编号接口。

用户点击「同意上传并生成配对码」后，笔上传一份经过筛选的适配报告，再显示四位数字。管理员输入四位码，SSH 终端直接显示这一份报告，无需在笔上二次确认。配对码只能用一次，5 分钟未配对失效，临时报告随会话清理。即使此时离开启动器，已分享的报告仍可在有效期内领取。在线点击「结束协助」撤销未用码，断网时本机立即退出，未用码在服务器最多仍有效 5 分钟。

配对后会话最长 30 分钟。后续请求新的采集时需核对六位十六进制任务编号并在笔上确认，拒绝会关闭整个会话。老版 0.1.36 仍会在首次配对时提示确认。

### SSH 端命令

仅在所有者 SSH 账户执行。示例中的 0081 和 ID 替换为实际值，配对码保留前导零。

```sh
denial-assist pair 0081
denial-assist list
denial-assist request ID hardware
denial-assist request ID logs
denial-assist history ID
denial-assist close ID
```

list 仅含已配对的未关闭会话。seen 为最近一次设备联系的 Unix 时间，不能据此认定设备始终在线。保留 pair 返回的 id，以便会话关闭后查询 history。管理员身份依赖服务器的 SSH 访问控制，部署时须核对该账户的授权密钥和 sudo 权限。CLI 通过本地私有 SQLite 操作，HTTP 没有管理端路由。管理员入口仅限 SSH 上的 root，数据库由独立的服务用户初始化。

## 运行边界

- 前台轮询只取任务类型和编号。被批准的任务以独立的一次性进程采集并上传，上传重试有上限。网络中断后可在笔上关闭，本地删除凭据会取消正在进行的提交。断网时服务端可能一直显示上次状态直到超时。设备重启会使旧凭据失效。「更多 → 启动偏好」可选每次重启后首次打开启动器即显示协助确认页，默认关闭。固件开机入口仅检查，不会被写入或接管。
- 操作记录含会话、任务、审批时间、耗时、采集返回码和经现有规则筛选的输出。服务器记录请求、批准、完成、关闭或超时。设备端再次使用时清理超过七天或总量超过 10 MiB 的报告，服务器会话结束 90 天后清理。旧版本 AMR 的独立卸载行为仍需实机验证。
- 公网接口为 POST /denial/assist/v1，证书使用现有分发域名信任链。部署模板为 denial-assist.service 和 nginx.conf。在 nginx 的 http 上下文声明 `limit_req_zone $binary_remote_addr zone=denial_assist:1m rate=2r/s;`，仅在目标 HTTPS 虚拟主机引入 location。服务只绑定 127.0.0.1:19176。启用前确认端口、限流区、SSH 单人权限和服务用户的数据目录。

## 离线验证

在 denial-port 根目录执行。主机集成测试需要 Linux 和 Go，临时构建使用回环地址，测试数据与生产分离。

```sh
node tools/test-launcher.mjs
(cd amr/downloader && GO111MODULE=off go test ./...)
python3 -B assist/test_assist.py -v
python3 -B assist/smoke.py
python3 tools/test-launcher-management.py
```

## 验收范围

本次按用户要求跳过真机验收。自动测试覆盖设备模拟、阻止重复配对、任务授权、会话过期、离线关闭、前台生命周期及启动偏好。实际触控、固件回收进程、设备 TLS 和开机后的实际界面仍未验证。
