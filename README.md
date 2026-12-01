# FreeAlwaysNode

在 [alwaysdata](https://www.alwaysdata.com) 免费版上，一条命令部署一个 **VLESS over XHTTP** 节点，部署完直接打印节点链接并保存到磁盘 `link.txt`。

本仓库是 [zhacha222/alwaysdata-xray](https://github.com/zhacha222/alwaysdata-xray) 的优化改版（方案思路源自 AppsGanin/alwaysdata-xray），改动见下方「与原版的区别」。

```
客户端 --HTTPS :443--> alwaysdata 站点代理 --HTTP--> 本机 Xray --> 互联网（法国 IP 出口）
```

免费托管只放行 HTTP(S)，WireGuard / Hysteria2 / 普通 TCP-UDP 协议都用不了，所以用 Xray 的 XHTTP 传输把 VLESS 流量裹进 HTTPS 请求里，借站点的证书和 443 端口对外。

> **风险提示**：alwaysdata 免费版官方条款禁止代理和需要 24/7 无人运行的程序，账号随时可能被暂停。只适合当随时可弃的备用节点，重要用途请用正经 VPS。
>
> 另外免费账号 **120 天不登录后台会被自动暂停**（登录一次即可恢复，节点会跟着回来）。
>
> 免费档配置：1/4 CPU、256MB 内存、1GB 硬盘（文件+数据库+邮箱共用），个人非营利使用，网站只能用 `<账号>.alwaysdata.net` 地址。注册时页面可能要求信用卡验证（不扣费），以页面为准，不想绑卡就不要继续。

## 与原版的区别

- **Xray 版本锁定**为已验证的 `v26.11.9`（可用 `ADX_XRAY_VERSION` 覆盖），不再每次追最新预发布版，避免上游改配置格式导致节点挂掉；
- **下载自动重试**：curl 加 `--retry` 和超时，网络抖动自动重试；
- **链接带 `fp=chrome`**：TLS 指纹伪装；
- **出站强制 IPv4**：freedom `domainStrategy=UseIPv4` + DNS 走 DoH，避免先试 IPv6 拖慢连接；
- **XHTTP 参数调优**：单包上限 2MB、发包间隔 10ms（效果以真机实测为准，不保证一定更快）；
- **默认多节点模式**：一次安装同时生成 3 条节点（XHTTP / XHTTP 高并发 / WS），三条同时在线——主入站按路径 `fallbacks` 分发到另外两个本机入站，客户端全导入哪条快用哪条。WS 是否能穿过 alwaysdata 代理未经验证，以真机实测为准；只想要单条可用 `ADX_TRANSPORT=xhttp` 或 `ADX_TRANSPORT=ws`。

原版实测参考（作者家网络）：v2rayN 延迟 476ms，出口法国巴黎。优化版的实际效果请以你自己的实测为准。

## 快速开始

**1. 注册并开 SSH**：alwaysdata 注册免费档，进面板 `Accès distant → SSH/SFTP`（英文界面 Remote access → SSH），确认 SSH 主机（`ssh-<账号>.alwaysdata.net`）和用户名。密码登录即可，不需要生成 SSH 密钥；想要免密也可以在 SSH 用户行点钥匙图标加公钥。

**2. SSH 登录后跑一键脚本**（Windows 打开 PowerShell）：

```
ssh <账号>@ssh-<账号>.alwaysdata.net
```

首次连接输 `yes`，然后输 SSH 密码（输入时不显示字符是正常的）。登录后运行：

```
curl -fsSL https://raw.githubusercontent.com/KJGX66F/FreeAlwaysNode/main/install.sh | bash
```

脚本做完这些事：

- 下载锁定版本的 Xray，按官方 `.dgst` 做 SHA-256 校验
- 生成 `secrets.env`（UUID + 随机 XHTTP 路径）和 `start.sh`，并校验配置
- **直接打印节点链接，并保存一份到 `~/xray/link.txt`**

重复运行是安全的：只升级 Xray 和脚本，UUID 不变、链接不变。

**3. 面板把站点指过来**（只做一次）：`Web → Sites` → 编辑 `<账号>.alwaysdata.net`

| 字段 | 值 |
| --- | --- |
| 类型 Type | **User program**（法语界面叫 **Programme utilisateur**） |
| 命令 Command | `/home/<账号>/xray/start.sh` |
| 工作目录 Working directory | **`xray`（只填相对目录名！）** |

> 最大的坑：工作目录**千万别填绝对路径**。面板会自动在前面拼 `/home/<账号>/`，填 `/home/<账号>/xray` 会变成 `/home/<账号>/home/<账号>/xray`，上游启动直接报 `No such file or directory`，站点返回 “Upstream not ready”。

保存（Valider）并重启站点（站点行最左边的圆形箭头图标）。浏览器打开 `https://<账号>.alwaysdata.net/` 显示 **404 是正常的**（Xray 不是网页服务）；在面板 `Avancé → Processes` 里能看到 `./xray run -c config.json` 在跑就说明起来了。

**4. 把打印出的 `vless://…` 链接导入客户端，完成。** 找回链接：`cat ~/xray/link.txt`。

## 客户端

XHTTP 需要 Xray 内核的客户端：

| 客户端 | 内核 | 可用 |
| --- | --- | --- |
| v2rayNG、v2rayN、Happ、v2RayTun、Streisand | Xray | ✅ |
| Hiddify、NekoBox 等 | sing-box | 对 XHTTP 支持不好，可能连不上 |

链接里已经带了 `mode=packet-up`：alwaysdata 的代理会打断 `stream-up` / `stream-one`，只能用 `packet-up`，别改。

## 日常维护

```
# 找回节点链接（存在服务器磁盘上）
ssh <账号>@ssh-<账号>.alwaysdata.net 'cat ~/xray/link.txt'

# 更新 Xray（重跑安装脚本，再去面板重启站点，链接不变）
curl -fsSL https://raw.githubusercontent.com/KJGX66F/FreeAlwaysNode/main/install.sh | bash

# 只装单条 WS（实验）：重跑脚本时加环境变量，再重启站点；切回多节点就不带参数重跑
ADX_TRANSPORT=ws bash ~/install.sh

# 换新链接（链接泄露时）：删掉密钥后重跑安装，再重启站点
ssh <账号>@ssh-<账号>.alwaysdata.net 'rm ~/xray/secrets.env'

# 卸载：先在面板把站点类型改回去，再运行
bash uninstall.sh
```

节点链接不要发到公开场合，录视频/截图记得打码。

## 文件说明

| 文件 | 说明 |
| --- | --- |
| `install.sh` | 一键安装脚本（自包含：在服务器上生成其余全部文件） |
| `uninstall.sh` | 卸载脚本（删除 `~/xray`） |
| 服务器上的 `start.sh` | 由 install.sh 生成：读面板给的 `$IP`/`$PORT` 和 `secrets.env`，现拼 Xray 配置并拉起 Xray |
| 服务器上的 `secrets.env` | UUID 和 XHTTP 路径，**不要提交到任何仓库** |
| 服务器上的 `link.txt` | 节点链接的磁盘副本，权限 600 |

## 致谢

- 原版一键脚本：[zhacha222/alwaysdata-xray](https://github.com/zhacha222/alwaysdata-xray)
- 方案思路：AppsGanin/alwaysdata-xray
