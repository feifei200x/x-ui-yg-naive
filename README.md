# x-ui-yg + NaiveProxy

一键安装 [甬哥 x-ui-yg](https://github.com/yonggekkk/x-ui-yg) 发布的原版面板和 Xray，使用独立 HTTPS 服务接入 NaiveProxy。保留 YG 终端菜单、原登录页、系统状态、节点列表和面板设置。NaiveProxy 服务参考 [feifei-Naiveproxy](https://github.com/feifei200x/feifei-Naiveproxy) 的 Caddy forward_proxy 和展示站配置。保留上游署名，不修改面板二进制文件。

## 新服务器安装

建议 Ubuntu 24.04 LTS，使用 systemd、apt，支持 amd64 与 arm64 安装分支。先将域名解析到本机，确保证书验证所需 TCP 80 可达。请通过云安全组将管理端口限制到受信任的来源。安装不更改云防火墙。

```bash
wget -O install.sh https://raw.githubusercontent.com/feifei200x/x-ui-yg-naive/main/install.sh && sudo bash install.sh
```

选择 1，填写域名、HTTPS 端口（默认 19885）、登录路径、管理员用户名与密码。已有匹配的 Certbot 证书会复用。没有证书时按提示确认签发。安装后通过输出的完整网址进入，路径末尾保留斜杠。不会自动创建代理节点。

```bash
sudo x-ui
sudo x-ui check
```

### 保留本机 DoH 分流（v1.3.6）

已有私密 DNS 分流的服务器可执行 `sudo x-ui 6` 更新。生成 443 端口配置时，面板会在 NaiveProxy 和展示网页之前导入本机已有的 `/etc/xui-naive/doh.route`。更新脚本、重启服务或重新保存节点时会继续使用该文件。其他端口以及没有该文件的服务器维持原有行为。

该文件为 Caddy 的 `route` 内部配置片段，由 root 管理，建议属组为 `ygnaive`、权限为 `0640`。仅允许对应域名和私密路径的 GET、POST 请求转到本机 DoH 后端，并拒绝其他 `/dns-query*` 请求。请勿将实际路径或密钥提交到仓库。更新前请备份本机文件，确认配置有效，错误的片段可能导致 443 服务无法启动。

此版本不自动安装 AdGuard Home，也不改动其缓存、日志周期、Xray DNS 或客户端设置。

### 网站访问统计（v1.3.5）

登录 X-UI，选择「网站访问统计」。按北京时间汇总展示站请求、独立 IP、响应字节、疑似爬虫和异常请求，可切换 7 天和 30 天。最近 100 条和今日高频 IP 每 10 秒刷新。统计从启用后开始，包含静态资源，独立 IP 不代表人数。跳转、内嵌网页仅统计本机收到的请求。

- 仅对配置域名进入展示处理的 GET 和 HEAD 计数。排除 CONNECT、代理认证、面板路径、订阅、/dns-query、/doh 和本机回环探测。查询字符串、原始请求头和原始浏览器标识不保存。访问路径中的长标识会被替换。自定义敏感路径应另行排除。
- 数据仅保存在本机 `/var/lib/yg-naive/visits.sqlite`，包含完整来源 IP。按时间和容量滚动清理，最多 30 天、5 万条、64 MiB 主库。高峰队列满时舍弃最早待写记录。统计基于尚未清理的记录，备份另行管理。
- [IP Geolocation by DB-IP](https://db-ip.com/) · City Lite 和 ASN Lite，采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 许可。安装时下载本地库，无需向外发送访客 IP。网络组织是 ASN 注册组织，地区、爬虫和设备均为估计。库下载失败不阻止服务启动。可用 `sudo x-ui geo-update` 更新数据库，会短暂重启网页和 NaiveProxy 服务。
- 更新已有服务器请用 `sudo x-ui 6`。升级前请备份自行修改的面板程序及生成的 Caddy 配置。

### 更新脚本和网页扩展（v1.3.4）

v1.3.4 修复网页切换 Xray 版本时写入 ZIP 报 `read-only file system` 的问题。安装脚本为面板设置独立工作目录 `/var/cache/xui-switch`，保留主程序目录的只读保护。维护程序校验 Xray 配置时会使用服务所需的证书组权限。

已有安装首次应用这项工作目录修复时会短暂重启 x-ui 和运行中的节点，建议在空闲时更新。已应用相同 `upgrade.conf` 的服务器会跳过这一步。

运行 `sudo x-ui 6` 或 `sudo x-ui update`，也可打开菜单后输入 6。运行 `sudo x-ui version` 查看本机版本。网页系统状态页和终端显示当前安装的脚本版本。此操作不升级 Xray 或 NaiveProxy 核心。

旧版如不支持直接传入数字，请先运行 `sudo x-ui` 再输入 6。若下载仍为旧版本，可用以下命令从 GitHub 内容接口更新已安装的面板。升级会短暂重启网页管理服务。

```bash
curl -fsSL -H 'Accept: application/vnd.github.raw+json' "https://api.github.com/repos/feifei200x/x-ui-yg-naive/contents/install.sh?ref=main&ts=$(date +%s)" -o install.sh && bash -n install.sh && sudo bash install.sh upgrade
```

### 系统依赖检查（v1.3.0）

安装和升级前自动检测系统环境。已安装的旧版可先选择菜单 6 更新，再用菜单 19 检查并补装。已下载新版脚本也可以直接执行以下命令。

```bash
sudo bash install.sh deps-check  # 仅检查，有缺项时返回非零
sudo bash install.sh deps        # 检查、补装并复检
```

安装后可使用 `sudo x-ui deps-check` 或 `sudo x-ui deps`。检查范围包括系统架构、systemd、用户管理及解压工具、Git、OpenSSL、CA 证书、Certbot 和续期定时器、二维码工具、系统 Python 3.9+、SQLite、TLS、aiohttp、yarl 等。Go 和 xcaddy 继续由核心编译流程管理。

依赖齐全时跳过 APT。缺项时使用系统软件源安装所需软件包和关联依赖，不执行全系统升级。若 Ubuntu 找不到软件包，请检查当前版本的 main 和 universe 软件源。系统架构不支持、未使用 systemd 或复检失败时停止，并显示原因。依赖检查不会开启 BBR、修改防火墙或申请证书。

- 保留原编号，移除 3、11、12 及 Argo、WARP、Psiphon 管理和默认 WARP 出站。4 修改账号和入口，5 管理运行状态，6 更新本项目脚本与扩展，7 生成本地订阅快照，8 查看日志，9 配置 BBR，10 管理证书，13 刷新状态，14 查看说明。
- 从 v1.2.2 起，面板监听 IP 留空时，HTTPS 管理入口默认监听 IPv4 和 IPv6。系统不支持 IPv6 时自动使用 IPv4。升级前请检查 IPv6 防火墙规则。如需仅监听 IPv4，可在面板设置中填写 `0.0.0.0`。指定具体 IP 时只绑定该地址。
- 原 x-ui 仅监听 127.0.0.1:17501。服务 yg-naive 对外提供 HTTPS，复用原登录会话。网页登录路径与端口请通过菜单 4 修改。默认使用 /etc/letsencrypt/live/域名/，续签后自动复制证书并重启扩展。
- 选「节点列表 → 添加节点 → NaiveProxy」，也可从左侧菜单进入。NaiveProxy 使用独立管理页，支持添加、编辑、删除、启停、重载、预览与分享。默认选择面板域名对应的已有证书。每个节点独占一个端口，其他域名需要对应证书。
- 伪装展示可选本地纯文本、HTTPS 反代、iframe 嵌入和 302 跳转。仅使用获得授权的站点。反代只接受公网 IPv4 的 HTTPS 根地址，不转发 Cookie，复杂站点可能出现资源或登录问题。禁止嵌入的站点请用跳转。
- NaiveProxy 不在 Xray 入站数据库中，不能使用原面板的 Xray 流量统计、到期和限额功能。订阅需手动重新生成，通用分享包含 NaiveProxy，Clash Meta 与 sing-box 仅生成适配的基础节点集合。高级传输、多用户节点等请使用原面板分享。令牌与链接含敏感数据，请妥善保管。
- 数据分别保存在 /etc/x-ui-yg/、/etc/xui-naive/ 与 /var/lib/yg-naive/，请一同备份。菜单 2 会停用本项目服务并将程序和配置移入 /root 下的备份目录，保留 Certbot 证书。
- 安装包固定校验 SHA-256。若上游替换文件，校验失败会停止。菜单 6 不自动替换面板或 Xray 二进制。已有 x-ui 的服务器会拒绝覆盖。
- 本版已在 Ubuntu 24.04 amd64 验证 HTTPS 登录、原版节点窗口、NaiveProxy 协议入口和启停状态。未在生产机创建节点。不要同旧版 naive.sh 扩展混装。

## 旧版本说明

仓库保留旧版 naive.sh，仅适合已安装原版面板的本机隧道场景。新装请使用上面的 install.sh。
