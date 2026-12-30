# x-ui-yg-naive

为 [甬哥 x-ui-yg](https://github.com/yonggekkk/x-ui-yg) 添加 NaiveProxy 网页管理。原项目发布的是编译好的面板，本项目通过本机反向代理在桌面和移动菜单插入 **NaiveProxy**。原面板地址、原数据库、原 x-ui 命令和 Xray 入站不变。通过扩展入口登录才会看到新菜单。

## 安装

推荐新机选 Ubuntu 24.04 LTS。适用于使用 systemd 和 apt 的 Ubuntu / Debian，架构 amd64、arm64。需要 root。脚本会在需要时安装 python3-aiohttp 和 curl。如未安装原版，将询问是否启动上游安装菜单，选择 1 完成安装后退出菜单。已安装的机器不需要重装。

```bash
wget -O /root/xui-naive.sh https://raw.githubusercontent.com/feifei200x/x-ui-yg-naive/main/naive.sh && bash /root/xui-naive.sh
```

按提示填写原面板端口、原面板路径、是否启用 HTTPS 和扩展端口。HTTP 面板须能由本机 127.0.0.1 访问。HTTPS 面板须有可信证书并能从服务器访问其域名。面板路径支持字母、数字、横线、下划线和斜杠。原版安装脚本由上游维护，运行前请自行审阅，尤其是其第三方软件下载逻辑。

## 登录与添加节点

1. 在电脑终端运行下面的 SSH 隧道，替换服务器地址，保持窗口开启。更换了本机端口时同步替换两处 17500。
2. 打开安装结束打印的网址，例如 http://127.0.0.1:17500/abc/ 。必须使用 127.0.0.1 和原面板实际路径。使用原账号登录，点击 **NaiveProxy → 添加节点**。不要向公网开放 17500。
3. 填写域名、端口、账号、密码。新增时密码留空自动生成，编辑时留空保留原密码。每个节点独占一个端口。域名需正确解析，放行节点端口。已安装独立 Caddy 的机器请避免使用已占用端口，不会导入或接管旧节点。
4. 自动申请证书需要满足 ACME 验证条件，建议使用空闲的 443。使用非标准端口或 80/443 已被占用时，优先使用已有证书。将完整链和私钥放在 /etc/xui-naive/certs/域名.crt 和 /etc/xui-naive/certs/域名.key，属主 root、属组 xui-naive、权限 640。续期后点击重载。
5. 可编辑、启停、重载、预览展示页、删除或复制含密码的分享链接。运行中只代表进程存活，请另外测试证书和客户端连接。NaiveProxy 由独立 Caddy 进程提供，不计入原 Xray 流量统计、限额、订阅或数据库备份。

```bash
ssh -N -L 127.0.0.1:17500:127.0.0.1:17500 root@服务器地址
```

## 伪装展示网页

- 本地页面可填写标题和正文，内容以纯文本显示，不依赖外部 CSS。
- 嵌入方式在原地址显示授权 HTTPS 网站。浏览器按源站路径加载图片和样式。禁止 iframe 的站点可能空白，第三方站点也能看到访客 IP。
- 302 跳转会改变浏览器地址。只使用有权限展示的内容。

## 检查内核与配置

原版使用 [Xray-core](https://github.com/XTLS/Xray-core)，与 [V2Ray](https://github.com/v2fly/v2ray-core) 格式有差异。以下命令使用本机实际内核校验，成功后将副本存入 /root，绝不覆盖原配置。副本可能包含密码。没有安装 V2Ray 时无需执行最后一条。可在配置绝对路径后指定内核绝对路径。

```bash
bash /root/xui-naive.sh check xray
bash /root/xui-naive.sh check xray /usr/local/x-ui/bin/config.json
bash /root/xui-naive.sh check v2ray /root/v2ray-config.json /usr/local/bin/v2ray
```

仅支持标准 JSON。针对甬哥模板，Xray 26.12.22 起按单个无认证 SOCKS、dialerProxy、freedom firewall 格式生成检查副本。V2Ray 侧使用 servers 与 proxySettings，遇到 Xray 专用 WireGuard 或 firewall 拒绝转换，避免丢失分流。仅处理已知模板字段，不提供任意配置的无损互转。确认副本并备份后再通过原面板维护模板，避免直接改运行时文件被覆盖。不会自动切换或升级 Xray。

## 维护

```bash
bash /root/xui-naive.sh status
journalctl -u xui-naive -n 50 --no-pager
bash /root/xui-naive.sh remove
```

重跑安装可更新扩展或同步变更后的面板地址。卸载原面板前先移除扩展服务。remove 保留 /opt/xui-naive、/var/lib/xui-naive 和 /etc/xui-naive；节点、密码、自动证书等需单独保密备份。使用甬哥预编译的 Caddy + [forwardproxy](https://github.com/klzgrad/forwardproxy)，按架构固定 SHA-256，若上游文件变化安装会停止。独立扩展不动原 /usr/bin/caddy。扩展入口用于常规网页管理，未代理 WebSocket，特殊功能可使用原地址。

## 验证范围

隔离环境 amd64，x-ui-yg 26.6.18 测试副本仅调整数据库目录。验证原登录和节点列表、两个菜单入口、未登录拒绝、跨站写入限制、节点操作、端口冲突恢复、临时证书下三种 HTTPS 展示响应和前端 DOM 表单。Xray 26.12.22 验证原完整模板及迁移副本，V2Ray 5.53.0 验证不含 WireGuard 的兼容模板。尚未在真实 VPS 验证完整 systemd 部署、外网签证、客户端端到端连接、ARM64 运行和原面板全部协议。上游界面或接口变更后可能需要适配。
