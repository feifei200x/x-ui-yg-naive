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
