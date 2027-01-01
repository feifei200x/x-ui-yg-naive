#!/usr/bin/env bash
# x-ui-yg + NaiveProxy | feifei200x
readonly SCRIPT_VERSION=1.3.6
# Original x-ui-yg by yonggekkk. Separate HTTPS gateway, no executable patching.
set -Eeuo pipefail
umask 077
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID == 0 ]] || { echo '请用 sudo x-ui 或 root 执行';exit 1; }
home=/opt/yg-naive
conf=/etc/xui-naive
app=/usr/local/x-ui
db=/etc/x-ui-yg/x-ui-yg.db
cache=/var/cache/xui-yg-naive
url=https://raw.githubusercontent.com/feifei200x/x-ui-yg-naive/main/install.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
self=$(readlink -f "$0")
cd /
fetch(){
 if ! echo "$2  $3"|sha256sum -c - >/dev/null 2>&1;then
  curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' "$1" -o "$tmp/download"
  echo "$2  $tmp/download"|sha256sum -c -
  mv "$tmp/download" "$3"
 fi
}
readconf(){
 listen=127.0.0.1
 read -r domain port path inner < "$conf/settings"
 if [[ -f /var/lib/yg-naive/entry-live.json ]]; then
  read -r port path listen < <(runuser -u ygnaive -- /usr/bin/python3 -I - <<'READENTRY'
import ipaddress,json,re
with open('/var/lib/yg-naive/entry-live.json') as f:v=json.load(f)
ip=ipaddress.ip_address(v['webListen'] or '127.0.0.1')
path=re.fullmatch(r'/([a-zA-Z0-9_-]{1,64})/',v['webBasePath']).group(1)
print(int(v['webPort']),path,{'0.0.0.0':'127.0.0.1','::':'[::1]'}.get(str(ip),'['+str(ip)+']' if ip.version==6 else ip))
READENTRY
  )
 fi
}
checkdomain(){
 [[ $domain =~ ^([a-z0-9][a-z0-9-]*\.)+[a-z]{2,63}$ ]] || { echo '请填写小写域名';exit 1; }
}
certs(){
 local live=/etc/letsencrypt/live/$domain
 if [[ ! -s $live/fullchain.pem ]];then
   echo '申请证书需要 TCP 80 可达。'
   read -rp '接受 https://letsencrypt.org/repository/ 订户协议并用 Certbot 签发？[y/N] ' ans
   [[ $ans == y ]] || exit 1
   certbot certonly --standalone -n --agree-tos --register-unsafely-without-email --keep-until-expiring --cert-name "$domain" -d "$domain"
 fi
 openssl verify -purpose sslserver -verify_hostname "$domain" -untrusted "$live/fullchain.pem" "$live/fullchain.pem"
 /usr/bin/python3 -I -c 'import ssl,sys; ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER).load_cert_chain(*sys.argv[1:])' "$live/fullchain.pem" "$live/privkey.pem"
 if ! cmp -s "$live/fullchain.pem" "$conf/certs/$domain.crt" || ! cmp -s "$live/privkey.pem" "$conf/certs/$domain.key";then
   install -m640 -g ygncert "$live/fullchain.pem" "$conf/certs/$domain.crt"
   install -m640 -g ygncert "$live/privkey.pem" "$conf/certs/$domain.key"
   if systemctl is-active --quiet x-ui;then systemctl restart x-ui;fi
   if systemctl is-active --quiet yg-naive;then systemctl restart yg-naive;fi
 fi
 mkdir -p /etc/letsencrypt/renewal-hooks/deploy
 cat > /etc/letsencrypt/renewal-hooks/deploy/81-yg-naive <<'HOOK'
#!/bin/bash
set -eu
read -r domain rest </etc/xui-naive/settings
if [[ $RENEWED_LINEAGE == "/etc/letsencrypt/live/$domain" ]];then /usr/bin/x-ui cert;fi
HOOK
 chmod 700 /etc/letsencrypt/renewal-hooks/deploy/81-yg-naive
 systemctl enable --now certbot.timer
}
askentry(){
 read -rp "HTTPS 面板端口 [$port] " answer;port=${answer:-$port}
 read -rp "登录路径 [$path] " answer;path=${answer:-$path};path=${path#/};path=${path%/}
 [[ $port =~ ^[1-9][0-9]{0,4}$ && $port -lt 65536 && $port != "$inner" && $path =~ ^[a-zA-Z0-9_-]{1,64}$ ]] || { echo '端口或路径不正确';exit 1; }
}
credentials(){
 read -rp '管理员用户名 ' user
 read -rsp '管理员密码（不回显） ' pass;echo
 [[ $user =~ ^[a-zA-Z0-9_.-]{1,48}$ && ${#pass} -ge 10 ]] || { echo '用户名无效或密码不足10位';exit 1; }
}
configure(){
 printf '%s %s %s %s\n' "$domain" "$port" "$path" "$inner" > "$conf/settings"
 /usr/bin/python3 -I - "$db" "$inner" "$path" "${user:-}" "$home/template.json" 3<<<"${pass:-}" <<'PY'
import os,sqlite3,sys,json
db,port,path,user,tpl=sys.argv[1:]
c=sqlite3.connect(db)
with c:
 if user:
  password=os.fdopen(3).readline().rstrip('\n')
  if c.execute('update users set username=?,password=? where id=1',(user,password)).rowcount!=1: raise SystemExit('管理员初始化失败')
 for k,v in dict(webListen='127.0.0.1',webPort=port,webBasePath='/'+path+'/',webCertFile='',webKeyFile='').items():
  c.execute('delete from settings where key=?',(k,))
  c.execute('insert into settings(key,value) values (?,?)',(k,v))
 if not c.execute("select 1 from settings where key='xrayTemplateConfig'").fetchone():
  c.execute('insert into settings(key,value) values (?,?)',('xrayTemplateConfig',open(tpl).read()))
PY
 unset pass
 chown ygcore:ygcore "$db"
 chmod 600 "$db"
 cat > /etc/systemd/system/yg-naive.service <<UNIT
[Unit]
Description=x-ui-yg HTTPS and NaiveProxy
After=network-online.target x-ui.service
Wants=x-ui.service
[Service]
User=ygnaive
Group=ygnaive
SupplementaryGroups=ygncert
StateDirectory=yg-naive
StateDirectoryMode=0700
WorkingDirectory=/var/lib/yg-naive
Environment=HOME=/var/lib/yg-naive
ExecStart=/usr/bin/python3 -I $home/manager.py http://127.0.0.1:$inner /$path/ $port $domain
Restart=on-failure
RestartSec=4
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
NoNewPrivileges=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
UMask=0077
KillMode=mixed
[Install]
WantedBy=multi-user.target
UNIT
 chmod 644 /etc/systemd/system/yg-naive.service
 systemctl daemon-reload
 systemctl enable x-ui yg-naive
 systemctl restart x-ui
 systemctl restart yg-naive
 health
}
health(){
 for n in {1..20};do
  if curl -fsS --noproxy '*' --resolve "$domain:$port:${listen:-127.0.0.1}" "https://$domain:$port/$path/" -o "$tmp/page" 2>/dev/null && grep -iq '<html' "$tmp/page";then
   echo "面板地址 https://$domain:$port/$path/";return
  fi
  sleep 1
 done
 echo '面板检查失败，请查看 journalctl -u x-ui -u yg-naive';exit 1
}
sred='\033[5;31m'
red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
blue='\033[0;36m'
bblue='\033[0;34m'
plain='\033[0m'
red(){ echo -e "\033[31m\033[01m$1\033[0m";}
green(){ echo -e "\033[32m\033[01m$1\033[0m";}
yellow(){ echo -e "\033[33m\033[01m$1\033[0m";}
blue(){ echo -e "\033[36m\033[01m$1\033[0m";}
white(){ echo -e "\033[37m\033[01m$1\033[0m";}
banner(){
white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"           
echo -e "${bblue} ░██     ░██      ░██ ██ ██         ░█${plain}█   ░██     ░██   ░██     ░█${red}█   ░██${plain}  "
echo -e "${bblue}  ░██   ░██      ░██    ░░██${plain}        ░██  ░██      ░██  ░██${red}      ░██  ░██${plain}   "
echo -e "${bblue}   ░██ ░██      ░██ ${plain}                ░██ ██        ░██ █${red}█        ░██ ██  ${plain}   "
echo -e "${bblue}     ░██        ░${plain}██    ░██ ██       ░██ ██        ░█${red}█ ██        ░██ ██  ${plain}  "
echo -e "${bblue}     ░██ ${plain}        ░██    ░░██        ░██ ░██       ░${red}██ ░██       ░██ ░██ ${plain}  "
echo -e "${bblue}     ░█${plain}█          ░██ ██ ██         ░██  ░░${red}██     ░██  ░░██     ░██  ░░██ ${plain}  "
white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~" 
white "甬哥Github项目  ：github.com/yonggekkk"
white "甬哥Blogger博客 ：ygkkk.blogspot.com"
white "甬哥YouTube频道 ：www.youtube.com/@ygkkk"
white "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~" 
white "X-ui-yg: V$SCRIPT_VERSION    脚本快捷方式：x-ui"
red "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~" 
}
# Check the same Python interpreter and isolated imports used by the services.
scan_dependencies(){
 local pair cmd pkg
 local -A needed=()
 local -a commands=(
   curl:curl openssl:openssl certbot:certbot qrencode:qrencode
   tar:tar gzip:gzip cmp:diffutils grep:grep sha256sum:coreutils
   getent:libc-bin groupadd:passwd useradd:passwd runuser:util-linux
   systemctl:systemd journalctl:systemd hostname:hostname
   pgrep:procps sysctl:procps modprobe:kmod git:git
 )
 for pair in "${commands[@]}"; do
   cmd=${pair%:*}; pkg=${pair#*:}
   if ! command -v "$cmd" >/dev/null; then
     echo "缺少命令 $cmd，需安装 $pkg"
     needed[$pkg]=1
   fi
 done
 if ! systemctl cat certbot.timer >/dev/null 2>&1;then
   echo '未检测到系统 Certbot 自动续期定时器'
   needed[certbot]=1
 fi
 if [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
   echo '缺少系统 CA 证书包'
   needed[ca-certificates]=1
 fi
 if ! /usr/bin/python3 -I -c 'import sys,asyncio,ssl,socket,sqlite3,zipfile,zlib,hashlib,urllib.request,ipaddress,py_compile,concurrent.futures,subprocess,secrets;sys.exit(sys.version_info < (3,9))' 2>/dev/null; then
   echo '缺少系统 Python 3.9+ 或所需标准库'
   needed[python3]=1
   needed[libpython3-stdlib]=1
 fi
 if ! /usr/bin/python3 -I -c 'from yarl import URL' 2>/dev/null; then
   echo '缺少 Python 模块 yarl 或导入失败'
   needed[python3-yarl]=1
 fi
 if ! /usr/bin/python3 -I -c 'from aiohttp import web, ClientSession, DummyCookieJar' 2>/dev/null; then
   echo '缺少 Python 模块 aiohttp 或导入失败'
   needed[python3-aiohttp]=1
 fi
 /usr/bin/python3 -I -c 'import maxminddb' 2>/dev/null || needed[python3-maxminddb]=1
 missing=("${!needed[@]}")
}
ensure_dependencies(){
 local -a missing=()
 local distro
 [[ -r /etc/os-release ]] || { echo '无法识别操作系统';return 1; }
 distro=$( . /etc/os-release; printf '%s:%s' "$ID" "${VERSION_ID:-}" )
 echo "正在检查 $distro 系统依赖，架构 $(uname -m)"
 case $(uname -m) in x86_64|aarch64) ;; *) echo '仅支持 amd64 与 arm64';return 1;; esac
 [[ -d /run/systemd/system ]] || { echo '需要以 systemd 启动的系统，无法通过补装软件包切换 PID 1';return 1; }
 scan_dependencies
 if (( ${#missing[@]} )); then
   echo "缺少或不可用的软件包：${missing[*]}"
   if [[ ${1:-} == check ]];then return 1;fi
   command -v apt-get >/dev/null || { echo '缺少 apt-get，无法自动安装';return 1; }
   install_dependencies "$distro" "${missing[@]}"
   hash -r
   if [[ " ${missing[*]} " == *" certbot "* ]];then systemctl daemon-reload;fi
   scan_dependencies
   if (( ${#missing[@]} ));then
     echo "复检失败：${missing[*]}。请检查系统 Python、软件包完整性及命令路径。"
     return 1
   fi
 fi
 systemctl show --property=Version --value >/dev/null || { echo '无法连接 systemd';return 1; }
 certbot --version >/dev/null || { echo 'Certbot 无法运行，请检查系统软件包';return 1; }
 echo '系统功能、命令及 Python 模块检查通过'
}
install_dependencies(){
 local distro=$1 opts_dir
 shift
 local -a opts=(-o Acquire::Retries=2)
 if [[ $distro == debian:11 ]];then
  echo 'Debian 11 已结束 LTS。本次仅用 Debian 官方签名归档安装依赖，不修改系统源。'
  opts_dir="$tmp/bullseye"
  install -d -m755 "$opts_dir" "$opts_dir/lists"
  chmod 711 "$tmp"
  cat > "$opts_dir/archive.list" <<'SOURCES'
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://archive.debian.org/debian bullseye main
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://archive.debian.org/debian-security bullseye-security main
SOURCES
  chmod 644 "$opts_dir/archive.list"
  opts+=(-o "Dir::Etc::sourcelist=$opts_dir/archive.list" -o Dir::Etc::sourceparts=-
         -o "Dir::State::lists=$opts_dir/lists" -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache=
         -o Acquire::https::Timeout=45 -o Acquire::Languages=none -o APT::Update::Error-Mode=any)
 fi
 local -x DEBIAN_FRONTEND=noninteractive
 # Run APT hooks with normal file permissions, not the installer's private umask.
 (
   umask 022
   apt-get "${opts[@]}" -o DPkg::Lock::Timeout=90 update || { echo 'APT 索引刷新失败，请检查网络及软件源';exit 1; }
   apt-get "${opts[@]}" -o DPkg::Lock::Timeout=90 install -y --no-install-recommends --no-remove "$@" || {
     echo '依赖安装失败。Ubuntu 请检查当前发行版的 main、universe 软件源及 APT 报错。'
     exit 1
   }
 )
 chmod 700 "$tmp"
}
install_yg(){
 [[ -d /run/systemd/system ]] || { echo '需要 systemd';exit 1; }
 if [[ -e $db || -e $app || -e /usr/bin/x-ui || -e /etc/systemd/system/x-ui.service ]]; then echo '已存在安装，停止覆盖。已安装本版请用 x-ui 菜单 6';exit 1;fi
 case $(uname -m) in
 x86_64) arch=amd64;yh=313680cfd17280334d654ad6d47b30a252f869aa572795ed257bc84e7f03f222;ch=9e4cfe86a7a12bd6cb4fb3641be850da2bcb4534a4797d307801bda530dd8974;;
 aarch64) arch=arm64;yh=a2272fc9a84a32f6e1442f3926e575df2f3588566b7cfa4b3b32c488ef037d2b;ch=e17517d2410e3667c16155f5e628b858d3e0ac49cc0abb8f234b65fd98387afd;;
 *) echo '仅支持 amd64 与 arm64';exit 1;;
 esac
 ensure_dependencies
 read -rp '面板域名（不含协议和端口） ' domain;checkdomain
 port=19885;path=$(openssl rand -hex 6);inner=17501
 askentry
 credentials
 /usr/bin/python3 -I - "$port" "$inner" <<'PY'
import socket,sys
for p in sys.argv[1:]:
 with socket.socket() as s:s.bind(('',int(p)))
PY
 install -d -m700 "$cache"
 fetch "https://github.com/yonggekkk/x-ui-yg/releases/download/xui_yg/x-ui-linux-$arch.tar.gz" "$yh" "$cache/yg.tgz"
 fetch "https://gitlab.com/rwkgyg/naiveproxy-yg/raw/main/caddy2-naive-linux-$arch.tar.gz" "$ch" "$cache/caddy.tgz"
 tar -xzf "$cache/yg.tgz" --no-same-owner -C "$tmp"
 tar -xzf "$cache/caddy.tgz" --no-same-owner -C "$tmp" caddy
 getent group ygncert >/dev/null || groupadd --system ygncert
 for u in ygcore ygnaive;do id "$u" >/dev/null 2>&1 || useradd -r -U -M -d /nonexistent -s /usr/sbin/nologin "$u";done
 install -d -m755 "$home" "$conf"
 install -d -m750 -g ygncert "$conf/certs"
 certs
 install -m755 "$tmp/caddy" "$home/caddy"
 runuser -u ygnaive -- "$home/caddy" list-modules | grep -Fx http.handlers.forward_proxy
 install -d -m700 -o ygcore -g ygcore /etc/x-ui-yg
 install -d -m755 "$app"
 install -m755 "$tmp/x-ui/x-ui" "$app/x-ui"
 cp -a "$tmp/x-ui/bin" "$app/"
 chmod 755 "$app/bin" "$app/bin/xray-linux-$arch"
 chmod 644 "$app"/bin/*.dat
 chown -R ygcore:ygcore "$app/bin"
 (cd "$app"; runuser -u ygcore -- ./x-ui setting -port "$inner" -webBasePath "/$path/" >/dev/null)
 cat > /etc/systemd/system/x-ui.service <<'UNIT'
[Unit]
Description=x-ui-yg
After=network.target
[Service]
User=ygcore
Group=ygcore
SupplementaryGroups=ygncert
WorkingDirectory=/usr/local/x-ui
Environment=HOME=/etc/x-ui-yg
ExecStart=/usr/local/x-ui/x-ui
Restart=on-failure
RestartSec=4
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
ReadWritePaths=/etc/x-ui-yg /usr/local/x-ui/bin
NoNewPrivileges=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
UMask=0077
[Install]
WantedBy=multi-user.target
UNIT
 chmod 644 /etc/systemd/system/x-ui.service
 setup_xray_workspace install
 resources
 install -m755 "$self" /usr/bin/x-ui
 configure
 echo '安装完成，使用 sudo x-ui 管理'
}
# Keep the panel binary read-only. The upstream updater writes its ZIP in cwd.
setup_xray_workspace(){
 local dir=/etc/systemd/system/x-ui.service.d
 local file="$dir/yg-xray-workspace.conf" spec="$tmp/workspace.conf"
 cat > "$spec" <<'UNIT'
[Service]
CacheDirectory=xui-switch
CacheDirectoryMode=0700
WorkingDirectory=/var/cache/xui-switch
ExecStartPre=/usr/bin/ln -sfnT /usr/local/x-ui/bin /var/cache/xui-switch/bin
UNIT
 # Recognize the identical manual fix without adding a second ExecStartPre.
 if cmp -s "$spec" "$file" || cmp -s "$spec" "$dir/upgrade.conf";then return 0;fi
 if [[ -e $file || -L $file ]];then echo "已有自定义配置，停止覆盖 $file";return 1;fi
 mkdir -p "$dir"
 install -m644 "$spec" "$file"
 if [[ $1 == upgrade ]];then
   echo '应用 Xray 升级目录配置，运行中的节点将短暂重启'
   if ! systemctl daemon-reload || ! systemctl try-restart x-ui;then
     echo '应用失败，恢复原服务配置'
     rm -f "$file"
     systemctl daemon-reload
     systemctl restart x-ui
     return 1
   fi
 fi
}
geo_update(){
 local k month
 for k in city asn;do
   for month in $(date -u +%Y-%m) $(date -u -d "$(date -u +%Y-%m-01) -1 day" +%Y-%m);do
     if curl --proto '=https' --proto-redir '=https' -fsSL --max-time 120 "https://download.db-ip.com/free/dbip-$k-lite-$month.mmdb.gz" -o "$tmp/$k.gz" &&
        gzip -dc "$tmp/$k.gz" >"$tmp/$k.mmdb" &&
        /usr/bin/python3 -I -c 'import maxminddb,sys;maxminddb.open_database(sys.argv[1]).close()' "$tmp/$k.mmdb";then
       install -m644 "$tmp/$k.mmdb" "$home/$k.mmdb.new"
       mv -f "$home/$k.mmdb.new" "$home/$k.mmdb"
       echo "DB-IP Lite $k $month"
       break
     fi
   done
   if [[ ! -s $home/$k.mmdb ]];then echo "本地 $k IP 库暂不可用，可稍后运行 x-ui geo-update";fi
 done
}
resources(){
 if [[ ! -s $home/city.mmdb || ! -s $home/asn.mmdb ]];then geo_update;fi
 cat > "$tmp/visits.html" <<'VISITEND'
<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>网站访问统计</title>
<style>
*{box-sizing:border-box}body{background:#f2f6fa;color:#172e47;font:14px/1.6 system-ui;margin:0}main{max-width:1380px;margin:auto;padding:3vw}header,nav,section{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
a,button{color:#1264aa;text-decoration:none}button{border:1px solid #d5e0ed;background:white;padding:7px 14px;border-radius:8px;cursor:pointer}button.active{background:#145ba3;color:white}article,section>div{background:white;border:1px solid #dce5ef;border-radius:14px;padding:18px;margin:12px 0;overflow:auto}section>div{flex:1;min-width:132px;margin:2px 0;color:#526881}b{display:block;color:#112e4c;font-size:24px}h1{font-size:26px;margin:10px 0}h2{font-size:17px;margin:0 0 8px}small,footer{color:#597088}table{width:100%;border-collapse:collapse;white-space:nowrap;font-size:13px;text-align:left}th,td{padding:9px;border-bottom:1px solid #edf2f7;max-width:320px;overflow:hidden;text-overflow:ellipsis}th{color:#60738d;background:#f6f9fd}tr:hover{background:#f1f8ff}#chart{display:flex;align-items:end;gap:5px;height:176px;margin:10px 0;min-width:540px}#chart div{flex:1;text-align:center;font-size:11px;color:#496382}i{display:block;background:linear-gradient(#23b4ae,#176cb8);border-radius:4px 4px 0 0;margin:3px auto;max-width:62px}#notice{color:#ac500c}
</style><main><header><a href="./">← 返回面板</a><nav><small id="live"></small><button id="refresh">刷新</button></nav></header>
<h1>网站访问统计</h1><p id="notice"></p><section id="metrics"></section>
<article><header><h2>每日请求量</h2><nav><button id="week" class="active">7 天</button><button id="month">30 天</button></nav></header><div id="chart"></div><small>北京时间 · 仅统计展示站 GET / HEAD 请求，包含资源和爬虫。独立 IP 不等同于人数。</small></article>
<article><h2>实时访问 · 最近 100 条</h2><table id="recent"></table></article>
<article><h2>今日访问最多的 IP</h2><table id="sources"></table></article>
<footer id="info"></footer><footer>设备、爬虫按浏览器标识推测，异常含错误响应和常见探测路径。归属地和网络组织仅供参考。<a href="https://db-ip.com/" rel="noreferrer">IP Geolocation by DB-IP</a> · CC BY 4.0</footer></main>
<script>
const $=id=>document.getElementById(id),el=(tag,value='')=>{let e=document.createElement(tag);e.textContent=value;return e}
let data,n=7,busy=false
function bytes(x){return x<1024?x+' B':x<1048576?(x/1024).toFixed(1)+' KiB':(x/1048576).toFixed(2)+' MiB'}
function table(id,labels,rows){let t=$(id);t.replaceChildren();for(let [i,row] of [labels,...rows].entries()){let tr=el('tr');for(let s of row){let cell=el(i?'td':'th',s);cell.title=s;tr.append(cell)}t.append(tr)}if(!rows.length)t.append(el('caption','暂无访问记录'))}
function plot(k){n=k;$('week').className=k===7?'active':'';$('month').className=k===30?'active':'';if(!data)return
let a=Object.entries(data.days).slice(-k),max=Math.max(1,...a.map(x=>x[1][0]));$('chart').replaceChildren()
for(let [date,[hits,ips]] of a){let d=el('div',hits),bar=el('i');bar.style.height=1+120*hits/max+'px';d.title=date+' · '+ips+' 个 IP';d.append(bar,date.slice(k===7?5:8));$('chart').append(d)}}
async function load(){if(busy)return;busy=true;try{
let r=await fetch('visits/api',{cache:'no-store'});if(!r.ok)throw Error();data=await r.json()
let [hits,ips,size,bots,bad]=Object.values(data.days).pop()
$('metrics').replaceChildren(...['今日请求','独立 IP','响应流量','疑似爬虫','异常请求'].map((s,i)=>{let d=el('div',s);d.append(el('b',[hits,ips,bytes(size),bots,bad][i]));return d}))
plot(n);table('recent',['时间','站点','访客 IP','地区','网络组织','路径','状态','响应','设备','浏览器','标记'],data.rows.map(([ts,site,ip,loc,isp,path,status,len,dev,ua,bot,bad])=>[ts,site,ip,loc,isp,path,status,bytes(len),dev,ua,[bot?'爬虫':'',bad?'异常':''].filter(Boolean).join(' / ')||'—']))
table('sources',['地区','网络组织','IP','请求数'],data.sources)
$('info').textContent='本地存储 '+data.total+' 条 · '+data.mb+' MiB · 最多保留 30 天、5 万条、64 MiB，按现存记录统计'
$('live').textContent='每 10 秒刷新 · '+new Date().toLocaleTimeString()
$('notice').textContent=data.geo?'':'本地 IP 库不完整，部分归属地暂不可用'
}catch{$('notice').textContent='读取失败，请检查面板登录状态或稍后刷新'}finally{busy=false}}
$('week').onclick=()=>plot(7);$('month').onclick=()=>plot(30);$('refresh').onclick=load;load();setInterval(()=>{if(!document.hidden)load()},10000)
</script></html>
VISITEND
 install -m644 "$tmp/visits.html" "$home/"
 cat > "$tmp/maint.py" <<'MAINTEND'
import os,sys,socket,subprocess as sp,platform,json,re,hashlib,zipfile,time,tempfile,shutil,stat,pwd,threading,urllib.request,ssl
from pathlib import Path as P
from concurrent.futures import ThreadPoolExecutor
base=P('/opt/yg-naive')
app=P('/usr/local/x-ui')
state=P('/var/lib/yg-maint')
sock='/run/yg-maint/control'
arch={'x86_64':'amd64','aarch64':'arm64'}[platform.machine()]
bins={'xray':app/('bin/xray-linux-'+arch),'caddy':base/'caddy'}
units={'xray':'x-ui','caddy':'yg-naive'}
accounts={'xray':'ygcore','caddy':'ygnaive'}
builder='ygbuild'
build=P('/var/cache/yg-build')
go=build/'go/bin/go'
actions=('check','backup','xray','caddy','all','go','renew','test','back-xray','back-caddy','validate')
lock=threading.Lock()
status={'busy':False,'message':'点击检查版本，获取上游更新信息','local':{},'latest':{},'back':{}}
class Failure(Exception):pass
def need(ok,msg):
    if not ok:raise Failure(msg)
def run(*args,user=None,cwd='/',timeout=30,env=None,cert_access=False):
    options={}
    if user:
        u=pwd.getpwnam(user)
        options=dict(user=u.pw_uid,group=u.pw_gid,extra_groups=os.getgrouplist(user,u.pw_gid))
        if cert_access:
            import grp
            gid=grp.getgrnam('ygncert').gr_gid
            if gid not in options['extra_groups']:options['extra_groups'].append(gid)
    e=dict(PATH='/usr/local/bin:/usr/bin:/bin',HOME=str(build) if user==builder else '/tmp',LANG='C.UTF-8')
    e.update(env or {})
    r=sp.run(args,**options,cwd=cwd,env=e,timeout=timeout,stdout=sp.PIPE,stderr=sp.DEVNULL,stdin=sp.DEVNULL)
    need(not r.returncode,P(args[0]).name+' 执行失败')
    return r.stdout.decode(errors='replace').strip()
def read(url):
    with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'yg-maint'}),timeout=20) as r:
        return json.load(r)
def get(url,dest,digest):
    need(re.fullmatch('[0-9a-f]{64}',digest),'缺少可信 SHA256，已停止')
    with urllib.request.urlopen(url,timeout=120) as r,dest.open('xb') as f:
        h=hashlib.sha256()
        while True:
            b=r.read(1048576)
            if not b:break
            h.update(b);f.write(b)
    need(h.hexdigest()==digest,'下载校验失败')
def release(version=''):
    return read('https://api.github.com/repos/XTLS/Xray-core/releases/'+('tags/'+version if version else 'latest'))
def gofile():
    return next(f for r in read('https://go.dev/dl/?mode=json') if r['stable'] for f in r['files'] if f['os']=='linux' and f['arch']==arch and f['kind']=='archive')
def remote(k):
    if k=='go':return gofile()['version']
    if k=='xray':return release()['tag_name']
    if k=='caddy':return read('https://proxy.golang.org/github.com/caddyserver/caddy/v2/@latest')['Version']
    try:return read('https://proxy.golang.org/github.com/klzgrad/forwardproxy/@v/naive.info')['Version']
    except Exception:
        commit=read('https://api.github.com/repos/klzgrad/forwardproxy/commits/naive')
        return commit['sha'][:12]
def fallback(fn):
    try:return fn()
    except Exception:return '未获取'
def check():
    with ThreadPoolExecutor(4) as pool:
        keys=['xray','caddy','plugin','go']
        status['latest']=dict(zip(keys,pool.map(lambda k:fallback(lambda:remote(k)),keys)))
def localver(k,f):
    v=run(f,'version',user=accounts[k]).split()
    return 'v'+v[1].lstrip('v') if k=='xray' else v[0]
def domain():return P('/etc/xui-naive/settings').read_text().split()[0]
def inspect():
    d={k:fallback(lambda:localver(k,f)) for k,f in bins.items()}
    info=fallback(lambda:run(bins['caddy'],'build-info',user='ygnaive'))
    m=re.search(r'github.com/klzgrad/forwardproxy\s+(v[^\s]+)',info)
    d['plugin']=m[1] if m else '预编译版未标明'
    d['go']=fallback(lambda:run(go,'version',user=builder).split()[2]) if go.exists() else '未安装专用工具链'
    d['compiler']=info.splitlines()[0].split()[-1] if info else '未知'
    def cert():
        path='/etc/xui-naive/certs/'+domain()+'.crt'
        expires=ssl.cert_time_to_seconds(ssl._ssl._test_decode_cert(path)['notAfter'])
        return time.strftime('%Y-%m-%d',time.gmtime(expires))+' UTC · 剩余 '+str(int((expires-time.time())//86400))+' 天'
    d['cert']=fallback(cert)
    d['timer']='运行中' if fallback(lambda:run('systemctl','is-active','certbot.timer'))=='active' else '未确认运行'
    status['at']=time.time()
    status['local']=d
    status['back']={k:(fallback(lambda:localver(k,state/k)) if (state/k).exists() else '无') for k in bins}
def progress(s):status['message']=s
def installgo(tmp):
    progress('下载并校验 Go 专用工具链')
    item=gofile()
    if go.exists() and fallback(lambda:run(go,'version',user=builder).split()[2])==item['version']:return
    archive=tmp.parent/'go.tgz'
    get('https://go.dev/dl/'+item['filename'],archive,item['sha256'])
    archive.chmod(0o644)
    run('tar','-xzf',archive,'-C',tmp,user=builder,timeout=150)
    need(run(tmp/'go/bin/go','version',user=builder).split()[2]==item['version'],'Go 版本不符')
    run('rm','-rf',build/'old',user=builder)
    if (build/'go').exists():(build/'go').rename(build/'old')
    (tmp/'go').rename(build/'go')
def compile_caddy(tmp):
    installgo(tmp)
    env=dict(PATH=str(go.parent)+':/usr/bin:/bin',GOBIN=str(tmp),GOMAXPROCS='2',GOFLAGS='-p=2',GOTOOLCHAIN='local',CGO_ENABLED='0')
    def g(*args):return run(*args,user=builder,cwd=tmp,env=env,timeout=1800)
    progress('解析 Caddy 和 NaiveProxy 插件版本')
    v=remote('caddy')
    p=g(go,'list','-m','-f','{{.Version}}','github.com/klzgrad/forwardproxy@naive')
    status['latest']={**status['latest'],'plugin':p,'caddy':v}
    progress('安装 xcaddy 并在线编译，首次可能需要数分钟')
    g(go,'install','github.com/caddyserver/xcaddy/cmd/xcaddy@latest')
    g(tmp/'xcaddy','build',v,'--output',tmp/'caddy','--with','github.com/caddyserver/forwardproxy=github.com/klzgrad/forwardproxy@'+p)
    need(localver('caddy',tmp/'caddy')==v and p in run(tmp/'caddy','build-info',user='ygnaive'),'编译版本不匹配')
def xdownload(tmp,version):
    progress('下载并校验 Xray 官方发行包')
    r=release(version)
    name='Xray-linux-'+('64' if arch=='amd64' else 'arm64-v8a')+'.zip'
    asset=next(a for a in r['assets'] if a['name']==name)
    get(asset['browser_download_url'],tmp/name,(asset.get('digest') or '').removeprefix('sha256:'))
    f=tmp/'xray'
    with zipfile.ZipFile(tmp/name) as z:f.write_bytes(z.read('xray'))
    f.chmod(0o755)
    need(localver('xray',f)==r['tag_name'],'Xray 版本不匹配')

def validate(k,f):
    progress('验证 '+k+' 核心及现有配置')
    if k=='xray':
        run(f,'run','-test','-config','bin/config.json',cwd=app,user='ygcore',cert_access=True,env={'XRAY_LOCATION_ASSET':str(app/'bin')})
    else:
        need('http.handlers.forward_proxy' in run(f,'list-modules',user='ygnaive').splitlines(),'缺少 forward_proxy')
        for cfg in P('/var/lib/yg-naive').glob('*.Caddyfile'):
            if re.fullmatch('[a-f0-9]{20}',cfg.stem):
                run(f,'validate','--config',cfg,'--adapter','caddyfile',user='ygnaive',env={'HOME':'/var/lib/yg-naive'})
def copyfile(src,dst):
    fd=os.open(src,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as inp:
        st=os.fstat(fd)
        need(stat.S_ISREG(st.st_mode) and 0<st.st_size<400000000,'核心文件异常')
        with tempfile.NamedTemporaryFile(dir=dst.parent,delete=False) as out:
            shutil.copyfileobj(inp,out)
            os.fchmod(out.fileno(),0o755)
        os.replace(out.name,dst)
def replace(k,src):
    if k=='caddy':copyfile(src,bins[k])
    else:
        run('/usr/bin/python3','-I','-c',"""import tempfile,os,shutil,sys
with tempfile.NamedTemporaryFile(dir='bin',delete=False) as f:
    with open(sys.argv[1],'rb') as s:shutil.copyfileobj(s,f)
    os.fchmod(f.fileno(),0o755)
os.replace(f.name,sys.argv[2])""",src,bins[k],user='ygcore',cwd=app)
def healthy(k):
    run('systemctl','is-active',units[k])
    if k=='caddy':
        run('/usr/bin/x-ui','check',timeout=35)
        nodes=json.loads(run('cat','/var/lib/yg-naive/nodes.json',user='ygnaive')) if P('/var/lib/yg-naive/nodes.json').exists() else {}
        expected=sum(bool(n.get('enabled')) for n in nodes.values())
        if expected:
            pids=run('pgrep','-u','ygnaive','-x','caddy').split()
            need(sum(os.path.samefile('/proc/'+p+'/exe',bins[k]) for p in pids)>=expected,'部分节点未恢复')
    else:
        need(any(os.path.samefile('/proc/'+p+'/exe',bins[k]) for p in run('pgrep','-u','ygcore','-f','bin/xray-linux-').split()),'Xray 进程未就绪')
def swap(keys,tmp):
    done=[]
    for k in keys:
        validate(k,tmp/k)
        copyfile(bins[k],tmp/(k+'.prev'))
    try:
        for k in keys:
            progress('正在切换 '+k+' 并检查服务')
            replace(k,tmp/k);done.append(k)
            run('systemctl','restart',units[k],timeout=120)
            time.sleep(5)
            healthy(k)
        for k in keys:copyfile(tmp/(k+'.prev'),state/k)
    except Exception:
        failed=[]
        for k in reversed(done):
            try:
                replace(k,tmp/(k+'.prev'))
                run('systemctl','restart',units[k],timeout=120)
                time.sleep(5);healthy(k)
            except Exception:failed.append(k)
        need(not failed,'恢复未通过，请立即检查 '+','.join(failed))
        raise Failure('切换失败，已恢复原核心')
def job(op,ver):
    try:
        inspect()
        if op=='check':
            check()
            need('未获取' not in status['latest'].values(),'部分上游查询失败，请稍后重试')
        elif op in ('renew','test'):
            progress('Certbot 正在检查 '+domain())
            args=['certbot','renew','--cert-name',domain(),'--non-interactive']
            run(*args,*(['--dry-run'] if op=='test' else []),timeout=480)
            if op=='renew':run('/usr/bin/x-ui','cert',timeout=120)
        elif op in ('backup','validate'):
            for k,f in bins.items():
                if op=='backup':copyfile(f,state/k)
                else:validate(k,f)
        else:
            with tempfile.TemporaryDirectory(dir=state) as t:
                tmp=P(t);tmp.chmod(0o755)
                keys=[]
                if op.startswith('back-'):
                    k=op[5:];need((state/k).exists(),'暂无可用备份')
                    copyfile(state/k,tmp/k);keys.append(k)
                if op in ('xray','all'):
                    if ver or remote('xray')!=status['local']['xray']:
                        xdownload(tmp,ver);keys.append('xray')
                if op in ('go','caddy','all'):
                    if op!='all' or any(remote(k)!=status['local'][k] for k in ('caddy','plugin')) or remote('go')!=status['local']['compiler']:
                        work=tmp/'work';work.mkdir();shutil.chown(work,user=builder);work.chmod(0o755)
                        if op=='go':installgo(work)
                        else:
                            compile_caddy(work);copyfile(work/'caddy',tmp/'caddy');keys.append('caddy')
                if keys:swap(keys,tmp)
                elif op!='go':
                    progress('已是最新版本，无需替换');return
        progress({'test':'续期演练通过，未替换证书','renew':'已按有效期检查续期，未到期时保留原证书','backup':'已保存两项核心备份','check':'版本检查完成','validate':'配置验证通过'}.get(op,'操作完成'))
    except Exception as e:
        progress(status['message']+' · '+(str(e) if isinstance(e,Failure) else type(e).__name__)+'，请检查网络和服务日志')
    finally:
        try:inspect()
        finally:status['busy']=False
def handle(msg):
    action=msg['action'];ver=msg.get('version','')
    need(action in actions+('status',) and isinstance(ver,str) and (not ver or action=='xray' and re.fullmatch(r'v[0-9]{1,4}\.[0-9]{1,3}\.[0-9]{1,3}',ver)),'操作或版本格式错误')
    if action=='status' and not status['busy'] and time.time()-status.get('at',0)>60:inspect()
    if action!='status':
        need(not status['busy'],'已有维护任务运行中')
        status.update(busy=True,message='正在执行 '+action)
        threading.Thread(target=job,args=(action,ver)).start()
    return status
def serve():
    P(sock).unlink(missing_ok=True)
    with socket.socket(socket.AF_UNIX) as server:
        server.bind(sock);shutil.chown(sock,group='ygnaive');os.chmod(sock,0o660);server.listen(8)
        inspect()
        while True:
            c,_=server.accept()
            with c:
                c.settimeout(2)
                try:
                    try:data=handle(json.loads(c.makefile('rb').readline(512)))
                    except Exception as e:data={'error':str(e) if isinstance(e,Failure) else '参数无效'}
                    c.sendall(json.dumps(data).encode())
                except OSError:pass
def cli(action,version=''):
    last=''
    while True:
        with socket.socket(socket.AF_UNIX) as c:
            c.connect(sock);c.sendall(json.dumps(dict(action=action,version=version)).encode()+b'\n')
            r=json.load(c.makefile())
        if 'error' in r:sys.exit(r['error'])
        if r['message']!=last:print(r['message'],flush=True);last=r['message']
        if not r['busy'] or action=='status':break
        time.sleep(2);action='status'
    for k,v in r['local'].items():print(k,v,r['latest'].get(k,''),'备份 '+r['back'][k] if k in r['back'] else '')
if __name__=='__main__':
    if sys.argv[1]=='serve':serve()
    else:cli(*sys.argv[1:])
MAINTEND
 cat > "$tmp/maint.html" <<'MAINTEND'
<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>核心升级与证书管理</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f0f2f5;color:#253042;font:15px/1.65 system-ui,sans-serif}nav{background:#17212c;color:white;padding:17px 5%;display:flex;gap:24px;align-items:center}a{color:#b8daff;text-decoration:none}main{max-width:1140px;margin:auto;padding:25px 4%}header,section,footer{display:flex;align-items:center;gap:10px;flex-wrap:wrap}h1{font-size:23px;margin:0 auto 0 0}h2{margin:0;font-size:17px}p,small{color:#697889;margin:5px 0}article{background:white;border-radius:6px;margin:16px 0;overflow:hidden}section{padding:20px;border-bottom:1px solid #edf0f4}section div{flex:1 1 340px;overflow-wrap:anywhere}button,input{border:1px solid #d6dee7;background:white;border-radius:4px;padding:8px 13px;font:inherit;color:#344558}button{cursor:pointer}button:hover{border-color:#1681d6;color:#1681d6}button.primary{background:#1677dc;color:white;border-color:#1677dc}button:disabled{opacity:.52;cursor:default}output{display:block;background:#e5f3ff;padding:12px 18px;border-left:3px solid #1681d6;margin-top:18px}input{width:150px}b{color:#136cb8;font-weight:500}footer{margin-top:18px}
</style><nav><strong>X-UI</strong><a href="./">系统状态</a><a href="inbounds">节点列表</a><a href="naive">NaiveProxy</a></nav>
<main><header><h1>核心升级与证书管理</h1><button data-op="check">检查版本</button><button class="primary" data-op="all">升级全部核心</button></header>
<output role="status">读取本机状态…</output>
<article>
<section><div><h2>Xray 核心</h2><p id="xray"></p><small id="bxray"></small></div><input id="ver" aria-label="指定 Xray 版本" placeholder="留空用稳定版"><button data-op="xray">升级 Xray</button><button data-op="back-xray">回退 Xray</button></section>
<section><div><h2>NaiveProxy · Caddy</h2><p id="caddy"></p><p id="plugin"></p><small id="bcaddy"></small></div><button data-op="caddy">在线编译并升级</button><button data-op="back-caddy">回退 Caddy</button></section>
<section><div><h2>Go 编译环境</h2><p id="go"></p><small id="compiler"></small></div><button data-op="go">安装或更新 Go</button></section>
<section><div><h2>域名证书</h2><p id="cert"></p><small id="timer"></small></div><button data-op="test">续期演练</button><button data-op="renew">检查并续期</button></section>
</article><footer><button data-op="validate">验证现有配置</button><button data-op="backup">备份两个核心</button></footer>
<p>升级前会验证配置并保存上一版核心。切换失败会尝试恢复。手动备份会覆盖上一份备份。</p><p>指定 Xray 版本请填写 v 开头的三段版本号。全部升级只选稳定版。续期由 Certbot 定时执行，手动检查仅在满足条件时更新。</p></main>
<script>
const el=id=>document.getElementById(id),out=document.querySelector('output'),buttons=[...document.querySelectorAll('button')]
let poll, current
async function request(action='status',version=''){
 clearTimeout(poll)
 buttons.forEach(b=>b.disabled=true)
 try{
 const res=await fetch('maintenance/api',{method:'POST',headers:{'Content-Type':'application/json','X-Naive':'1'},body:JSON.stringify({action,version}),signal:AbortSignal.timeout(10000)})
 if(res.status===403){out.textContent='登录已过期，请从系统状态重新登录';return}
 if(!res.ok)throw Error()
 const s=await res.json()
 if(s.error){out.textContent=s.error;poll=setTimeout(()=>request(),4000);return}
 current=s
 out.textContent=(s.busy?'执行中 · ':'')+s.message
 for(const k of ['xray','caddy','plugin','go']){
 el(k).textContent=(k==='plugin'?'插件 ':'当前 ')+(s.local[k]||'读取中')+'　 上游 '+(s.latest[k]||'待检查')
 if(k in s.back)el('b'+k).textContent='可回退版本　'+s.back[k]
 }
 el('compiler').textContent='当前 Caddy 编译版本　'+(s.local.compiler||'—')
 el('cert').textContent=location.hostname+'　'+(s.local.cert||'—')
 el('timer').textContent='自动续期定时器　'+(s.local.timer||'—')
 buttons.forEach(b=>b.disabled=s.busy||(b.dataset.op.startsWith('back-')&&s.back[b.dataset.op.slice(5)]==='无'))
 if(s.busy)poll=setTimeout(()=>request(),2500)
 }catch{out.textContent='正在重新连接管理服务，请稍候…';poll=setTimeout(()=>request(),4000)}
}
for(const b of buttons)b.onclick=()=>{
 const op=b.dataset.op,v=op==='xray'?el('ver').value.trim():''
 if(v&&!/^v\d{1,4}\.\d{1,3}\.\d{1,3}$/.test(v)){out.textContent='版本号示例 v26.12.22';return}
 if(['check','validate'].includes(op)||confirm('确认执行「'+b.textContent+'」'+v+'？'+({backup:'将覆盖两份旧备份。',test:'将联系测试签发服务并临时使用 TCP 80。',go:'仅更新专用编译环境。',renew:'证书变化时将重启相关服务。'}[op]||'可能短暂中断相关节点，切换期间请勿重启服务器。')))request(op,v)
}
request()
</script></html>
MAINTEND
 printf 'SCRIPT_VERSION = b"V%s"\n' "$SCRIPT_VERSION" > "$tmp/manager.py"
 cat >> "$tmp/manager.py" <<'MANAGER'
import ssl
import socket,ipaddress,asyncio, json, os, re, secrets, html, sys
from pathlib import Path
from aiohttp import web, ClientSession, DummyCookieJar
from urllib.parse import urlsplit, quote
from yarl import URL

os.umask(0o077)
ROOT=Path(__file__).resolve().parent
DATA=Path.cwd()
STATE=DATA/'nodes.json'
CADDY=str(ROOT/'caddy')
target,base,port=sys.argv[1:4]
host=sys.argv[4]
authority=host+(':'+port if port!='443' else '')
origin='https://'+authority
nodes=json.loads(STATE.read_text()) if STATE.exists() else {}
processes={}
lock=asyncio.Lock()
domain=r'(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}'
def check(ok,msg):
    if not ok: raise ValueError(msg)

from urllib.parse import urlencode
import subprocess
internal=base
certdir=Path('/etc/xui-naive/certs')
live,draft,trial=[DATA/('entry-'+i+'.json') for i in ('live','draft','trial')]
initial=dict(webListen='',webPort=int(port),webBasePath=base,webCertFile=str(certdir/(host+'.crt')),webKeyFile=str(certdir/(host+'.key')))
def load_entry(f,other):
    return json.loads(f.read_text()) if f.is_file() else other
def store_entry(f,obj):
    tmp=f.with_suffix('.tmp')
    tmp.write_text(json.dumps(obj))
    tmp.replace(f)
def validate_entry(v):
    addr=v['webListen']
    if addr:
        check('%' not in addr and not ipaddress.ip_address(addr).is_multicast,'请填写本机 IP，留空监听所有 IPv4 地址')
    check(1<=v['webPort']<=65535 and v['webPort']!=urlsplit(target).port,'面板端口无效或与内部服务冲突')
    check(re.fullmatch(r'/[A-Za-z0-9_-]{1,64}/',v['webBasePath']),'根路径请使用 /名称/，名称为 1–64 位英文、数字、横线或下划线')
    for k in ('webCertFile','webKeyFile'):
        f=Path(v[k])
        check(f.parent==certdir and not f.is_symlink() and f.is_file() and os.access(f,os.R_OK),'证书和密钥须为 '+str(certdir)+'/ 下可读的普通文件')
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    try:ctx.load_cert_chain(v['webCertFile'],v['webKeyFile'],password=lambda:'')
    except (OSError,ValueError):raise ValueError('证书链与私钥不匹配，或证书格式不正确')
    crt=v['webCertFile']
    check(subprocess.run(['openssl','verify','-purpose','sslserver','-verify_hostname',host,'-untrusted',crt,crt],stdout=-3,stderr=-3,timeout=5).returncode==0,'证书不受信任、已过期或域名不匹配')
    return ctx
def panel_hosts(addr):
    if addr:
        return [addr]
    hosts=['0.0.0.0']
    if socket.has_ipv6:
        try:
            with socket.socket(socket.AF_INET6) as probe:
                probe.setsockopt(socket.IPPROTO_IPV6,socket.IPV6_V6ONLY,1)
                probe.bind(('::',0))
        except OSError:
            return hosts
        hosts.append('::')
    return hosts

def preflight(v):
    validate_entry(v)
    same_port=v['webPort']==current['webPort']
    if same_port and v['webListen']==current['webListen']:return
    active=panel_hosts(current['webListen']) if same_port else []
    for ip in panel_hosts(v['webListen']):
        ipv6=':' in ip
        # The running panel may already own this address family.
        overlap=any((':' in old)==ipv6 for old in active)
        try:
            with socket.socket(socket.AF_INET6 if ipv6 else socket.AF_INET) as sock:
                if ipv6:sock.setsockopt(socket.IPPROTO_IPV6,socket.IPV6_V6ONLY,1)
                sock.bind((ip,0 if overlap else v['webPort']))
        except OSError:raise ValueError('监听 IP 不属于本机或端口已占用')
def choose_entry():
    global current,base,port,authority,origin,trying
    current=load_entry(live,initial)
    trying=False
    if trial.exists():
        try:
            v=load_entry(trial,None)
            trial.unlink(missing_ok=True)
            preflight(v)
            current=v
            trying=True
        except Exception:
            draft.unlink(missing_ok=True)
            trial.unlink(missing_ok=True)
    base=current['webBasePath'];port=str(current['webPort'])
    authority=host+(':'+port if port!='443' else '')
    origin='https://'+authority
async def relaunch(delay=1):
    await asyncio.sleep(delay)
    async with lock:
        for i in list(processes):await stop(i)
        os.execv(sys.executable,[sys.executable,'-I',*sys.argv])
async def rollback_watch():
    await asyncio.sleep(120)
    if trying:
        draft.unlink(missing_ok=True)
        await relaunch(0)
def confirm_entry():
    global trying
    if trying:
        store_entry(live,current)
        draft.unlink(missing_ok=True)
        trying=False
async def settings_api(r,action):
    if r.method!='POST':raise web.HTTPMethodNotAllowed(r.method,['POST'])
    if action!='all' and r.headers.get('Origin')!=origin:raise web.HTTPForbidden()
    session=r.app['http']
    cookies={'Cookie':r.headers.get('Cookie','')}
    endpoint=target+internal+'xui/setting/'
    async with session.post(endpoint+'all',headers=cookies,allow_redirects=False) as reply:
        if reply.status!=200 or reply.content_type!='application/json':raise web.HTTPForbidden()
        info=await reply.json()
        if info.get('success') is not True:raise web.HTTPForbidden()
    def result(ok,msg):
        return web.json_response(dict(success=ok,msg=msg),headers={'Cache-Control':'no-store'})
    async with lock:
        if action=='all':
            confirm_entry()
            info['obj'].update(load_entry(draft,current))
            return web.json_response(info,headers={'Cache-Control':'no-store'})
        if trial.exists():return result(False,'正在切换入口，请稍候')
        try:
            if action=='update':
                fields=dict(await r.post())
                v={k:fields[k].strip() for k in initial}
                v['webPort']=int(v['webPort'])
                preflight(v)
                # The upstream panel always stays on its private listener.
                fields.update(webListen='127.0.0.1',webPort=str(urlsplit(target).port),webBasePath=internal,webCertFile='',webKeyFile='')
                async with session.post(endpoint+'update',headers=cookies,data=fields,allow_redirects=False) as reply:
                    parsed=await reply.json()
                    if not parsed.get('success'):return web.json_response(parsed)
                if v==current:draft.unlink(missing_ok=True)
                else:store_entry(draft,v)
                return result(True,'配置已保存，重启面板后生效')
            v=load_entry(draft,current)
            preflight(v)
            async with session.post(endpoint+'restartPanel',headers=cookies,allow_redirects=False) as reply:
                parsed=await reply.json()
                if not parsed.get('success'):return web.json_response(parsed)
            if v!=current:
                store_entry(trial,v)
                asyncio.create_task(relaunch())
            return result(True,'正在重启面板')
        except (ValueError,KeyError,OSError) as exc:
            return result(False,'无法保存或应用设置：'+str(exc)[:160])


PROTOCOLS={'dual':'h1 h2 h3','h2':'h1 h2','h3':'h3'}
probe_token=secrets.token_hex(16)

def listening(i,p):
    result={'tcp':False,'udp':False}
    if not running(i):return result
    proc=Path('/proc')/str(processes[i].pid)
    try:
        sockets=set()
        for fd in (proc/'fd').iterdir():
            try:sockets.add(os.readlink(fd))
            except OSError:pass
        for proto,state in [('tcp','0A'),('udp','07')]:
            for suffix in ('','6'):
                f=proc/'net'/(proto+suffix)
                if not f.exists():continue
                for line in f.read_text().splitlines()[1:]:
                    a=line.split()
                    if len(a)>9 and a[3]==state and int(a[1].split(':')[-1],16)==p and 'socket:['+a[9]+']' in sockets:
                        result[proto]=True
                        break
    except OSError:return dict(tcp=None,udp=None)
    return result

async def http3check(i,d):
    import tempfile
    validate(d)
    p,h=d['port'],d['host']
    if d.get('transport')=='h2':return '未启用 H3'
    if not running(i):return '节点未运行'
    if listening(i,p)['udp'] is False:return '未检测到 UDP 监听'
    uri='/'+probe_token
    def probe():
        def call(*args):
            return subprocess.run(['curl','-q','-s','--noproxy','*','--max-time','4','-o','/dev/null','-w','%{http_code}',*args],capture_output=True,timeout=6).stdout==b'204'
        if b'HTTP3' in subprocess.check_output(['curl','-V'],timeout=3):
            return call('--http3-only','--resolve',f'{h}:{p}:127.0.0.1',f'https://{h}:{p}{uri}')
        # On distributions without HTTP/3 curl, Caddy makes the QUIC request.
        with tempfile.TemporaryDirectory(dir='/tmp') as tmp:
            sock=Path(tmp)/'probe.sock'
            cfg=Path(tmp)/'Caddyfile'
            cfg.write_text(f'''{{
 admin off
 persist_config off
 auto_https off
}}
http:// {{
 bind unix/{sock}
 reverse_proxy https://127.0.0.1:{p} {{
  header_up Host {h}
  transport http {{
   versions 3
   tls_server_name {h}
  }}
 }}
}}
''')
            import time
            proc=subprocess.Popen([CADDY,'run','--config',str(cfg)],stdout=-3,stderr=-3)
            try:
                for _ in range(40):
                    if proc.poll() is not None:return False
                    if sock.exists():return call('--unix-socket',str(sock),'http://localhost'+uri)
                    time.sleep(.05)
                return False
            finally:
                proc.terminate()
                try:proc.wait(2)
                except subprocess.TimeoutExpired:proc.kill();proc.wait()
    try:ok=await asyncio.to_thread(probe)
    except (OSError,subprocess.SubprocessError):return '检测工具不可用'
    return '本机 H3 握手及请求通过' if ok else '本机 H3 未通过，请检查证书及服务'


def validate(d):
    check(d.get('transport','dual') in PROTOCOLS,'传输协议无效')
    check(re.fullmatch(domain,d['host']),'请填写有效域名')
    check(1<=d['port']<=65535 and d['port'] not in (80,int(port),urlsplit(target).port),'端口无效或已保留')
    check(re.fullmatch(r'[A-Za-z0-9_.-]{1,48}',d['user']),'用户名限英文、数字、点、横线和下划线')
    check(re.fullmatch(r'[A-Za-z0-9_@.+!-]{12,96}',d['password']),'密码需 12–96 位，可用英文数字和 _@.+!-')
    check(d['mode'] in ['local','frame','redirect','mirror'],'展示类型错误')
    check(0<len(d['title'])<=80 and len(d['body'])<=2000,'标题或正文长度不正确')
    if d['mode']!='local':
        u=urlsplit(d['url'])
        check(re.fullmatch(r"https://[A-Za-z0-9./_?&=%~:+-]{1,500}",d['url']) and
              re.fullmatch(domain,u.hostname or '') and u.hostname!=d['host'] and u.port in (None,443),'请填写其他网站的 HTTPS 地址')
    check(d['tls'] in ('auto','files'),'证书类型错误')

# Only the display handler selects this named log. No raw access log on disk.
import sqlite3, time, datetime, functools
from collections import deque
from contextlib import closing
from urllib.parse import unquote
visit_db=DATA/'visits.sqlite'
pending=deque(maxlen=4096)
readers=set()
tz=datetime.timezone(datetime.timedelta(hours=8))
def day(ts):
    return datetime.datetime.fromtimestamp(ts,tz).date()

@functools.lru_cache(maxsize=2)
def geo_reader(kind):
    try:
        import maxminddb
        return maxminddb.open_database(str(ROOT/(kind+'.mmdb')))
    except Exception:return None

@functools.lru_cache(maxsize=2048)
def location(ip):
    def lookup(kind):
        try:return geo_reader(kind).get(ip) or {}
        except Exception:return {}
    def label(obj):
        names=obj.get('names',{})
        return names.get('zh-CN') or names.get('en') or obj.get('iso_code','')
    city,asn=lookup('city'),lookup('asn')
    region=' · '.join(dict.fromkeys(filter(None,map(label,[city.get('country',{}),*city.get('subdivisions',[]),city.get('city',{})]))))
    return region or '未知',asn.get('autonomous_system_organization') or '未知'

def visit_row(data,site):
    if data.get('logger')!='http.log.access.visits':return
    ip=ipaddress.ip_address(data['ip'])
    if ip.is_loopback:return
    path=data['uri']
    for _ in range(3):path=unquote(path)
    path=re.split('[?#]',path)[0]
    if not path.startswith('/') or re.search(r'dns-query|/doh|/sub/|/xui/|%|\\',path,re.I) or path.startswith(base):return
    path=re.sub('[a-zA-Z0-9_-]{20,}','…',path).encode()[:240].decode(errors='ignore')
    ua=(data.get('ua') or '')[:600].lower()
    bot=int(bool(re.search('bot|spider|crawler|slurp|bingpreview|headless',ua)))
    device='爬虫' if bot else '平板' if 'ipad' in ua else '手机' if re.search('mobile|android|iphone',ua) else '电脑' if re.search('windows|macintosh|x11|linux',ua) else '未知'
    browser=next((v for k,v in [('edg/','Edge'),('firefox','Firefox'),('chrome','Chrome'),('safari','Safari'),('curl','curl')] if k in ua),'其他')
    status=int(data['status'])
    abnormal=int(status>=400 or bool(re.search(r'/\.env|/wp-admin|/\.git|/phpmyadmin',path,re.I)))
    return (int(time.time()),site,str(ip),path,status,int(data.get('size',0)),device,browser,bot,abnormal)

async def absorb(stream,site):
    while True:
        try:line=await stream.readline()
        except ValueError:continue
        if not line:break
        try:
            row=visit_row(json.loads(line),site)
            if row:pending.append(row)
        except Exception:continue

def save_visits(rows):
    with closing(sqlite3.connect(visit_db)) as db,db:
        db.execute('pragma max_page_count=16384')
        db.execute('pragma secure_delete=ON')
        db.execute('create table if not exists hits(id integer primary key, ts integer, site text, ip text, path text, status integer, size integer, device text, browser text, bot integer, abnormal integer)')
        db.execute('create index if not exists hits_time on hits(ts)')
        db.execute('delete from hits where ts < ?', (int(time.time())-30*86400,))
        db.execute('delete from hits where id <= (select max(id) from hits)-?',(50000-len(rows),))
        db.executemany('insert into hits values(NULL,?,?,?,?,?,?,?,?,?,?)',rows)

async def flush_visits():
    last=0
    while True:
        if pending or time.monotonic()-last>300 or not last:
            rows=list(pending)
            pending.clear()
            try:await asyncio.to_thread(save_visits,rows)
            except Exception:print('网站统计写入失败',flush=True)
            last=time.monotonic()
        await asyncio.sleep(1)

def report():
    today=day(time.time())
    days={str(today-datetime.timedelta(days=n)):[0,0,0,0,0] for n in reversed(range(30))}
    with closing(sqlite3.connect(visit_db)) as db:
        for d,*values in db.execute("select date(ts,'unixepoch','+8 hours'),count(*),count(distinct ip),sum(size),sum(bot),sum(abnormal) from hits group by 1"):
            if d in days:days[d]=values
        rows=[(datetime.datetime.fromtimestamp(ts,tz).strftime('%m-%d %H:%M:%S'),site,ip,*location(ip),*rest)
              for ts,site,ip,*rest in db.execute('select ts,site,ip,path,status,size,device,browser,bot,abnormal from hits order by id desc limit 100')]
        sources=[(*location(ip),ip,count) for ip,count in db.execute("select ip,count(*) from hits where date(ts,'unixepoch','+8 hours')=? group by ip order by 2 desc limit 10",(str(today),))]
        total=db.execute('select count(*) from hits').fetchone()[0]
    return dict(days=days,rows=rows,sources=sources,total=total,mb=round(visit_db.stat().st_size/1048576,2),geo=all(geo_reader(k) is not None for k in ('city','asn')))

def render(i,d):
    validate(d)
    folder=DATA/i
    folder.mkdir(exist_ok=True)
    name=html.escape(d['title'])
    page=f"""<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{name}</title>
<style>body{{margin:0;background:#f3f6fa;color:#163448;font:18px/1.8 system-ui}}main{{max-width:680px;margin:14vh auto;padding:36px}}h1{{line-height:1.2;font-size:clamp(32px,6vw,64px)}}p{{white-space:pre-wrap}}iframe{{position:fixed;inset:0;width:100%;height:100%;border:0}}</style>"""
    url=d['url']
    if d['mode']=='frame':
        page+=f'<iframe referrerpolicy="no-referrer" sandbox="allow-scripts allow-same-origin" src="{html.escape(url)}"></iframe>'
    else:
        page+=f'<main><h1>{name}</h1><p>{html.escape(d["body"])}</p></main>'
    (folder/'index.html').write_text(page+'</html>')
    h,p=d['host'],d['port']
    tls=f'tls /etc/xui-naive/certs/{h}.crt /etc/xui-naive/certs/{h}.key' if d['tls']=='files' else ''
    display=f'redir "{url}" 302' if d['mode']=='redirect' else f'''root * "{folder}"
        rewrite * /index.html
        file_server'''
    if d['mode']=='mirror':
        u=urlsplit(url)
        check(u.path in ('','/') and not u.query and u.hostname!=host,'反向代理仅支持其他站点的 HTTPS 根地址')
        addresses=[r[4][0] for r in socket.getaddrinfo(u.hostname,443,type=socket.SOCK_STREAM)]
        check(addresses and all(ipaddress.ip_address(a).is_global and not ipaddress.ip_address(a).is_multicast for a in addresses),'只允许公网网站')
        ip=next((x for x in addresses if ':' not in x),None)
        check(ip,'反代站点需要 IPv4')
        display=f"""reverse_proxy https://{ip} {{
            header_up Host {u.hostname}
            header_up -Authorization
            header_up -Proxy-Authorization
            header_up -Cookie
            header_down -Set-Cookie
            transport http {{
                tls_server_name {u.hostname}
            }}
        }}"""
    # Keep private DoH routing outside generated files and script updates.
    doh_route=certdir.parent/'doh.route'
    doh_import=f'import {doh_route}' if p==443 and doh_route.is_file() else ''
    config=DATA/(i+'.Caddyfile')
    config.write_text(f'''{{
    admin off
    log default {{
        exclude http.log.access
    }}
    servers {{
        protocols {PROTOCOLS[d.get('transport','dual')]}
    }}
    auto_https {'off' if tls else 'disable_redirects'}
}}
https://:{p}, https://{h}:{p} {{
    {tls}
    log visits {{
        no_hostname
        output stdout
        format filter {{
            wrap json
            fields {{
                request delete
                resp_headers delete
            }}
        }}
    }}
    @display {{
        host {h}
        method GET HEAD
        not path /dns-query* /doh* /sub/* {base}*
        not header Proxy-Authorization *
        not header Authorization *
        not header Content-Type application/dns-message*
        not header Accept *application/dns-message*
    }}
    route {{
        respond /{probe_token} 204
        {doh_import}
        forward_proxy {{
            basic_auth {d['user']} {d['password']}
            hide_ip
            hide_via
            probe_resistance
        }}
        log_name @display visits
        log_append @display ip {{remote_host}}
        log_append @display uri {{http.request.orig_uri.path}}
        log_append @display ua {{header.User-Agent}}
        {display}
    }}
}}
''')
    return config

async def stop(i):
    proc=processes.pop(i,None)
    if proc and proc.returncode is None:
        proc.terminate()
        try: await asyncio.wait_for(proc.wait(),6)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()

async def apply(i,d):
    cfg=render(i,d) if d else None
    if d and d['enabled']:
        opts=['--adapter','caddyfile','--config',str(cfg)]
        test=await asyncio.create_subprocess_exec(CADDY,'validate',*opts,stdout=-3,stderr=-3)
        check(await test.wait()==0,'Caddy 校验失败，请检查证书和模块')
    await stop(i)
    if d and d['enabled']:
        proc=processes[i]=await asyncio.create_subprocess_exec(CADDY,'run',*opts,stdout=asyncio.subprocess.PIPE)
        reader=asyncio.create_task(absorb(proc.stdout,d['host']+':'+str(d['port'])))
        readers.add(reader)
        reader.add_done_callback(readers.discard)
        await asyncio.sleep(1)
        check(proc.returncode is None,'启动失败，请检查端口或证书')
    elif cfg:
        cfg.unlink(missing_ok=True)
    if not d:
        (DATA/(i+'.Caddyfile')).unlink(missing_ok=True)
        (DATA/i/'index.html').unlink(missing_ok=True)
        if (DATA/i).is_dir(): (DATA/i).rmdir()

def running(i):
    return i in processes and processes[i].returncode is None

async def change(req):
    async with lock:
        a=await req.json()
        op=a['op']
        i=a.get('id','')
        old=nodes.get(i)
        if op=='probe' and old:
            return {'message':await http3check(i,old)}
        if op!='list':
            check(op in ('save','toggle','delete','share','restart') and (old or (not i and op=='save')),'操作无效')
            if op=='share':
                link='naive+https://{}:{}@{}:{}'.format(quote(old['user'],safe=''),quote(old['password'],safe=''),old['host'],old['port'])
                mode=old.get('transport','dual')
                links={}
                if mode!='h3':links['h2']=link
                if mode!='h2':links['h3']=link.replace('naive+https://','naive+quic://',1)
                return {'link':next(iter(links.values())),'links':links}
            i=i or secrets.token_hex(10)
            d=dict(old or {})
            if op=='save':
                d.update({k:str(a[k]).strip() for k in ('host','user','title','body','mode','url','tls')})
                d['transport']=str(a.get('transport',d.get('transport','dual')))
                d.update(port=int(a['port']),password=a.get('password') or d.get('password') or secrets.token_urlsafe(21),enabled=bool(a['enabled']))
                validate(d)
                check(all(k==i or x['port']!=d['port'] for k,x in nodes.items()),'节点端口重复')
            if op=='toggle': d['enabled']=not d['enabled']
            new=dict(nodes)
            if op=='delete': del new[i]
            else: new[i]=d
            tmp=STATE.with_suffix('.tmp')
            tmp.write_text(json.dumps(new,ensure_ascii=False))
            try:
                await apply(i,new.get(i))
                tmp.replace(STATE)
            except Exception:
                tmp.unlink(missing_ok=True)
                await apply(i,old)
                raise
            nodes.clear()
            nodes.update(new)
        return {'nodes':[dict({k:v for k,v in x.items() if k!='password'},id=i,running=running(i),listeners=listening(i,x['port'])) for i,x in nodes.items()]}

async def route(r):
    if r.headers.get("Host")!=authority: raise web.HTTPForbidden()
    path=r.path
    if r.method not in ('HEAD','GET') and r.headers.get('Origin',origin)!=origin: raise web.HTTPForbidden()
    if path==base.rstrip('/'):raise web.HTTPFound(base)
    if not r.raw_path.startswith(base) or '//' in path or '..' in path.split('/') or '%' in path:raise web.HTTPNotFound()
    if path in [base+'xui/setting/'+name for name in ('all','update','restartPanel')]:
        return await settings_api(r,path.rsplit('/',1)[1])
    if path.startswith(base+'sub/'):
        root=Path('/etc/xui-naive/sub')
        fmt=path.split('/')[-1]
        if fmt not in ['base64','sing','clash'] or not (root/'token').exists() or not secrets.compare_digest(path.encode(),(base+'sub/'+(root/'token').read_text().strip()+'/'+fmt).encode()):
            raise web.HTTPNotFound()
        return web.Response(body=(root/fmt).read_bytes(),content_type='text/plain',headers={'Cache-Control':'no-store'})
    api=base+'xui/naive' 
    session=r.app['http']
    maint=base+'xui/maintenance'
    visits=base+'xui/visits'
    if path in (api,api+'/api',maint,maint+'/api',visits,visits+'/api'):
        async with session.post(target+internal+'xui/inbound/list',headers={'Cookie':r.headers.get('Cookie','')},allow_redirects=False) as res:
            if res.status!=200 or res.content_type!='application/json' or (await res.json()).get('success') is not True:
                raise web.HTTPForbidden(text='请先登录原面板')
        headers={'Cache-Control':'no-store','X-Frame-Options':'DENY','Referrer-Policy':'no-referrer'}
        if path==visits:return web.Response(text=(ROOT/'visits.html').read_text(),content_type='text/html',headers=headers)
        if path==visits+'/api':return web.json_response(await asyncio.to_thread(report),headers=headers)
        if path==maint:return web.Response(text=(ROOT/'maint.html').read_text(),content_type='text/html',headers=headers)
        if path==maint+'/api':
            if r.method!='POST' or r.headers.get('Origin')!=origin or r.content_type!='application/json' or r.headers.get('X-Naive')!='1':raise web.HTTPForbidden()
            if not r.content_length or r.content_length>400:raise web.HTTPBadRequest()
            msg=await r.json()
            if not isinstance(msg,dict):raise web.HTTPBadRequest()
            try:
                reader,writer=await asyncio.open_unix_connection('/run/yg-maint/control')
                try:
                    writer.write(json.dumps(msg).encode()+b'\n')
                    await writer.drain()
                    result=json.loads(await asyncio.wait_for(reader.read(),8))
                finally:writer.close()
                return web.json_response(result,headers=headers)
            except (OSError,asyncio.TimeoutError):raise web.HTTPServiceUnavailable()
        if path==api: return web.Response(text=(ROOT/'ui.html').read_text(),content_type='text/html',headers=headers)
        if r.method!='POST' or r.headers.get('Origin')!=origin or r.content_type!='application/json' or r.headers.get('X-Naive')!='1':
            raise web.HTTPForbidden()
        try: return web.json_response(await change(r),headers=headers)
        except ValueError as e: return web.json_response({'error':str(e)},status=400,headers=headers)
        except Exception: return web.json_response({'error':'操作失败，请检查服务日志及磁盘权限'},status=500,headers=headers)
    if not path.startswith(base): raise web.HTTPNotFound()
    skip={'host','connection','content-length','transfer-encoding','accept-encoding','upgrade','proxy-authorization'}
    h={k:v for k,v in r.headers.items() if k.lower() not in skip}
    h['Accept-Encoding']='identity'
    async with session.request(r.method,URL(target+internal+r.raw_path[len(base):],encoded=True),headers=h,data=await r.read(),allow_redirects=False) as res:
        data=await res.read()
        if path==base+'assets/js/model/xray.js' and res.status==200:
            # New TLS forms use the managed certificate pair for this installation.
            data=data.replace(b'/root/ygkkkca/cert.crt',initial['webCertFile'].encode())
            data=data.replace(b'/root/ygkkkca/private.key',initial['webKeyFile'].encode())
            # Normalize only share fields, never rewrite the stored inbound.
            start=data.find(b'    genVmessLink(')
            end=data.find(b'    async genLink(',start)
            if 0<=start<end:
                js=data[start:end]
                for field in (b'this.stream.tls.server',b"this.stream.tls.settings[0]['serverName']"):
                    js=js.replace(field,b'ygShareHost('+field+b')')
                data=data[:start]+js+data[end:]+br"""
function ygShareHost(value) {
    if (typeof value !== 'string') return value;
    return value.trim().replace(/^https?:\/\//i, '').replace(/^\/+|\/+$/g, '').trim();
}
"""
        if res.content_type=='text/html':
            data=data.replace(b'/assets/js/model/xray.js?',b'/assets/js/model/xray.js?certdefaults=1&sharefix=1&')
        if res.content_type=='text/html' and base!=internal:
            for prefix in (b'"',b"'",b'`'):
                data=data.replace(prefix+internal.encode(),prefix+base.encode())
                data=data.replace(prefix+internal.replace('/',r'\/').encode(),prefix+base.replace('/',r'\/').encode())
        if res.content_type=='text/html' and path.startswith(base+'xui/'):
            # Only replace the upstream dashboard badge, never core versions.
            data=re.sub(rb'(X-ui-yg:\s*<a-tag\b[^>]*>)[Vv]?\d+(?:\.\d+)+(?=</a-tag>)',
                        lambda m:m[1]+SCRIPT_VERSION,data,count=1)
            marker=f'<a-menu-item key="{base}xui/inbounds">'.encode()
            item=f'<a-menu-item key="{api}"><a-icon type="global"></a-icon><span>NaiveProxy</span></a-menu-item>'.encode()
            item+=f'<a-menu-item key="{base}xui/maintenance"><a-icon type="tool"></a-icon><span>核心升级与证书管理</span></a-menu-item>'.encode()
            item+=f'<a-menu-item key="{visits}"><a-icon type="bar-chart"></a-icon><span>网站访问统计</span></a-menu-item>'.encode()
            data=data.replace(marker,item+marker)
            if path==base+'xui/inbounds':
                box='<label style="display:block;margin-top:12px">分享链接（点击全选，请勿外传）<textarea readonly rows="3" spellcheck="false" autocomplete="off" style="display:block;width:100%;padding:6px;word-break:break-all" @click="$event.target.select()" :value="FIELD"></textarea></label>'
                for marker,field in ((b'</inbound-info>','infoModal.linkText'),(b'<canvas id="qrCode" style="width: 100%; height: 100%;"></canvas>','qrModal.copyText')):
                    data=data.replace(marker,marker+box.replace('FIELD',field).encode(),1)
                data=data.replace(b'<a-select v-model="inbound.protocol"',b'<a-select :value="inbound.protocol" @change="pickProtocol"')
                data=data.replace(b'[[ p ]]</a-select-option>',b'[[ p ]]</a-select-option><a-select-option value="naiveproxy">NaiveProxy</a-select-option>',1)
                data=data.replace(b'streamNetworkChange(oldValue) {',b"pickProtocol(v){if(v==='naiveproxy'){location.href='naive?add=1';return}this.inbound.protocol=v},streamNetworkChange(oldValue) {",1)
                data=data.replace('添加节点</a-button>'.encode(),('添加节点</a-button><a-button href="'+api+'">NaiveProxy</a-button>').encode(),1)
            if path==base+'xui/setting':
                text=data.decode()
                text=re.sub(r'(<setting-list-item type="textarea" title="自定义配置模版" desc=").*?("(\s+)v-model="allSetting.xrayTemplateConfig")',r'\1配置 Xray 路由与出站。\2',text,flags=re.S)
                text=text.replace('/root/ygkkkca/cert.crt',initial['webCertFile']).replace('/root/ygkkkca/private.key',initial['webKeyFile'])
                text=text.replace('默认留空监听所有 IP','留空监听所有 IPv4 地址').replace('登录地址：IP地址 或者 证书域名:端口/abc/',f'当前入口：{origin}{base}。更改后请在 120 秒内登录并打开面板设置，否则自动恢复。')
                text=text.replace("async restartPanel() {","async restartPanel() { const dest='https://'+location.hostname+':'+this.allSetting.webPort+this.allSetting.webBasePath;")
                text=re.sub("content: '确定要重启面板吗？[^']+'","content: '重启后将打开 '+dest+' 。入口变更后，请在 120 秒内登录并打开面板设置，否则自动恢复原入口。'",text)
                text=text.replace('location.reload();',"location.assign(dest+'xui/setting');")
                data=text.encode()
        out=web.Response(body=data,status=res.status)
        for k,v in res.headers.items():
            if k.lower() not in skip|{'content-encoding','etag'}:
                if k.lower()=='set-cookie':
                    v=v.replace('Path='+internal,'Path='+base)
                    v+='; Secure; HttpOnly; SameSite=Lax'
                out.headers.add(k,v.replace(target,origin).replace(internal,base,1) if k.lower()=='location' else v)
        out.headers['X-Frame-Options']='DENY'
        out.headers['Referrer-Policy']='no-referrer'
        return out

async def start(app):
    app['visits_task']=asyncio.create_task(flush_visits())
    if trying:app["timer"]=asyncio.create_task(rollback_watch())
    app['http']=ClientSession(cookie_jar=DummyCookieJar(),trust_env=False)
    for i,d in nodes.items():
        try: await apply(i,d)
        except Exception: print('节点启动失败',i,flush=True)

async def close(app):
    await app['http'].close()
    for i in list(processes): await stop(i)
    if readers:await asyncio.gather(*list(readers),return_exceptions=True)
    app['visits_task'].cancel()
    await asyncio.gather(app['visits_task'],return_exceptions=True)
    if pending:await asyncio.to_thread(save_visits,list(pending))

if __name__=='__main__':
    choose_entry()
    app=web.Application(client_max_size=64*1024**2)
    app.router.add_route('*','/{tail:.*}',route)
    app.on_startup.append(start)
    app.on_cleanup.append(close)
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(current['webCertFile'],current['webKeyFile'],password=lambda:'')
    web.run_app(app,host=panel_hosts(current['webListen']),port=int(port),ssl_context=ctx,access_log=None)

MANAGER
 cat > "$tmp/ui.html" <<'UIHTML'
<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>NaiveProxy · x-ui-yg</title>
<style>
*{box-sizing:border-box}body{margin:0;color:#142942;background:#f2f5f9;font:15px/1.6 system-ui}header{background:#001529;padding:18px 5%;color:white}a{color:inherit;text-decoration:none}main{max-width:1180px;margin:40px auto;padding:0 4%}section,dialog{border:none;background:white;border-radius:12px;padding:20px;box-shadow:0 4px 18px #1429420b}section{overflow:auto}dialog{width:min(94%,600px);max-height:92vh;color:inherit}dialog::backdrop{background:#00152980}h1,h2{margin:8px 0}small,p{color:#60748b}button,input,textarea,select{font:inherit;padding:7px 12px;border:1px solid #d6e0ea;border-radius:6px;background:white;color:inherit}button{cursor:pointer;color:#1668bb;margin:3px}button:hover{background:#e5f3ff}.primary,.primary:hover{color:white;background:#1677ff}input,select,textarea{width:100%;margin:4px 0 10px}input[type=checkbox]{width:auto}table{border-collapse:collapse;width:100%;white-space:nowrap}td,th{text-align:left;padding:14px 8px;border-bottom:1px solid #ecf0f3}th{color:#60748b}.bar{display:flex;align-items:center;justify-content:space-between;gap:14px}.bar>*{flex:1}.bar button{flex:none}.danger{color:#c53434}#notice{color:#9e4c04}td:nth-child(5){white-space:pre-line}td:last-child{white-space:normal;min-width:175px}
#shareBox{width:min(94%,720px)}#shares{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(245px,100%),1fr));gap:16px}
#shares div{padding:14px;border:1px solid #d6e0ea;border-radius:10px;text-align:center;min-width:0}#shares canvas{display:block;width:min(100%,242px);height:auto;margin:8px auto}#shares textarea{font-size:13px;overflow-wrap:anywhere}
</style>
<header><a href="inbounds">← x-ui-yg　/　节点列表</a>　　NaiveProxy</header>
<main><div class="bar"><h1>NaiveProxy</h1><button onclick="refresh()">刷新</button><button class="primary" onclick="edit()">＋ 添加节点</button></div>
<p>H2 使用 TCP，H3 使用 UDP。双协议请同时放行同一端口的 TCP 和 UDP。本机检测不代表公网连通。</p>
<section><table><thead><tr><th>节点地址</th><th>用户</th><th>传输协议</th><th>运行状态</th><th>端口检测</th><th>展示网页</th><th>操作</th></tr></thead><tbody id="rows"></tbody></table><p id="notice"></p></section>
<dialog id="modal"><form id="form"><h2 id="heading"></h2>
<div class="bar"><label>域名<input name="host" required placeholder="node.example.org"></label><label>端口<input name="port" type="number" min="1" max="65535" required value="443"></label></div>
<div class="bar"><label>用户名<input name="user" required autocomplete="off"></label><label>密码<input name="password" type="password" autocomplete="new-password" placeholder="新增留空自动生成，编辑留空保留"></label></div>
<label>传输协议<select name="transport"><option value="dual">H2 + H3 双协议（推荐）</option><option value="h2">HTTP/2（H2 · TCP）</option><option value="h3">HTTP/3（H3 · QUIC / UDP）</option></select></label>
<small>仅 H3 时普通浏览器可能无法直接预览展示站。建议使用已有证书。</small>
<label>证书<select name="tls"><option value="auto">自动申请（建议使用 443）</option><option value="files">已有证书 /etc/xui-naive/certs/域名.crt 和 .key</option></select></label>
<label>伪装展示网页<select name="mode" onchange="fields()"><option value="local">本地自定义页面</option><option value="mirror">HTTPS 反向代理（仅根地址）</option><option value="frame">嵌入外站，保留当前网址</option><option value="redirect">302 跳转到外站</option></select></label>
<label>页面标题<input name="title" value="Welcome" maxlength="80" required></label>
<label id="copytext">正文<textarea name="body" maxlength="2000" rows="3">欢迎访问本站。</textarea></label>
<label id="external">HTTPS 展示网址<input name="url" placeholder="https://example.org/"><small>反代仅适用于公开静态站点，不转发 Cookie。仅使用获得授权的站点。外站禁止嵌入时请选择跳转。</small></label>
<div class="bar"><label><input type="checkbox" name="enabled" checked> 启用节点</label><button type="button" onclick="modal.close()">取消</button><button class="primary">保存并应用</button></div></form></dialog>
<dialog id="shareBox"><div class="bar"><h2>节点分享</h2><button onclick="shareBox.close()">关闭</button></div><p>二维码和链接包含密码，请妥善保管。请使用支持对应协议的客户端。</p><div id="shares"></div></dialog></main>
<script src="../assets/qrcode/qrious.min.js"></script>
<script>
const f=document.querySelector('#form'),el=f.elements,modal=document.querySelector('#modal'),rows=document.querySelector('#rows'),shareBox=document.querySelector('#shareBox')
function showShares(links){
 const panel=document.querySelector('#shares')
 panel.replaceChildren()
 for(const [kind,value] of Object.entries(links)){
 const box=document.createElement('div'),label=document.createElement('strong'),canvas=document.createElement('canvas'),field=document.createElement('textarea'),copy=document.createElement('button')
 const name=kind.toUpperCase()
 label.textContent=name+(kind==='h2'?' · HTTPS / TCP':' · QUIC / UDP')
 field.value=value;field.readOnly=true;field.rows=4;field.spellcheck=false;field.onclick=()=>field.select()
 copy.textContent='复制 '+name+' 链接'
 copy.onclick=async()=>{try{await navigator.clipboard.writeText(value);copy.textContent='已复制 '+name}catch{field.select();copy.textContent='已选中，请手动复制'}}
 box.append(label,canvas,field,copy);panel.append(box)
 try{new QRious({element:canvas,value,size:420,padding:24,level:'M'})}
 catch{canvas.replaceWith('二维码生成失败，请复制链接')}
 }
 shareBox.showModal()
}
shareBox.onclose=()=>document.querySelector('#shares').replaceChildren()
function socketLabel(type,state){return type+(state==null?' 未知':state?' 已监听':' 未监听')}

let current=''
async function api(op,args={}){
 const res=await fetch(location.pathname+'/api',{method:'POST',headers:{'Content-Type':'application/json','X-Naive':'1'},body:JSON.stringify({...args,op})})
 if(res.status===403)throw Error('登录已过期，请返回面板登录')
 const data=await res.json()
 if(!res.ok)throw Error(data.error||'请求失败')
 return data
}
function fields(){
 document.querySelector('#copytext').hidden=el.mode.value!=='local'
 document.querySelector('#external').hidden=el.mode.value==='local'
}
function edit(n={}){
 current=n.id||'';f.reset();el.host.value=location.hostname;el.tls.value='files'
 for(const k of Object.keys(n))if(el.namedItem(k))el.namedItem(k).value=n[k]
 el.enabled.checked=n.enabled!==false
 document.querySelector('#heading').textContent=current?'编辑节点':'添加节点'
 fields();modal.showModal()
}
async function refresh(){
 try{
 const data=await api('list');rows.replaceChildren()
 document.querySelector('#notice').textContent=data.nodes.length?'':'尚未添加 NaiveProxy 节点'
 for(const n of data.nodes){
 const tr=rows.insertRow()
 for(const v of [n.host+':'+n.port,n.user,({h2:'H2',h3:'H3',dual:'H2 + H3'})[n.transport||'dual'],n.running?'运行中':n.enabled?'异常':'停用',socketLabel('TCP',n.listeners.tcp)+'\n'+socketLabel('UDP',n.listeners.udp),{local:'本地',mirror:'反向代理',frame:'嵌入',redirect:'跳转'}[n.mode]])tr.insertCell().textContent=v
 const actions=tr.insertCell()
 for(const [op,label] of Object.entries({edit:'编辑',toggle:n.enabled?'停用':'启用',restart:'重载',share:'分享',probe:'检测 H3',preview:'预览',delete:'删除'})){
 const b=document.createElement('button');actions.append(b);b.textContent=label
 if(op==='probe'&&(!n.running||n.transport==='h2'))b.disabled=true
 if(op==='probe')b.title='只检测服务器本机的 HTTP/3 请求'
 if(op==='delete')b.className='danger'
 b.onclick=async()=>{
 try{
 if(op==='edit')return edit(n)
 if(op==='preview')return window.open('https://'+n.host+':'+n.port+'/','_blank','noopener,noreferrer')
 if(op==='delete'&&!confirm('删除 '+n.host+':'+n.port+'？'))return
 b.disabled=true
 const d=await api(op,{id:n.id})
 if(op==='share'){showShares(d.links);return}
 if(op==='probe'){tr.cells[4].textContent=tr.cells[4].textContent.split('\n').slice(0,2).join('\n')+'\n'+d.message;return}
 await refresh()
 }catch(e){alert(e.message)}finally{b.disabled=false}
 }
 }
 }
 }catch(e){document.querySelector('#notice').textContent=e.message}
}

f.onsubmit=async e=>{
 e.preventDefault();const b=f.querySelector('.primary');b.disabled=true
 try{await api('save',{...Object.fromEntries(new FormData(f)),id:current,enabled:el.enabled.checked});modal.close();await refresh()}
 catch(err){alert(err.message)}finally{b.disabled=false}
}
refresh()
if(location.search==='?add=1'){edit();el.host.value=location.hostname;el.tls.value='files';history.replaceState(null,'',location.pathname)}
</script></html>
UIHTML
 cat > "$tmp/template.json" <<'CONFIG'
{"api": {"services": ["HandlerService", "LoggerService", "StatsService"], "tag": "api"}, "inbounds": [{"listen": "127.0.0.1", "port": 62789, "protocol": "dokodemo-door", "settings": {"address": "127.0.0.1"}, "tag": "api"}], "policy": {"system": {"statsInboundDownlink": true, "statsInboundUplink": true}, "levels": {"0": {"statsUserDownlink": true, "statsUserUplink": true}}}, "outbounds": [{"protocol": "freedom", "tag": "blocked", "settings": {"firewall": [{"action": "block"}]}}, {"tag": "direct", "protocol": "freedom", "streamSettings": {"sockopt": {"domainStrategy": "UseIP"}}}, {"tag": "vps-outbound-v4", "protocol": "freedom", "streamSettings": {"sockopt": {"domainStrategy": "UseIPv4v6"}}}, {"tag": "vps-outbound-v6", "protocol": "freedom", "streamSettings": {"sockopt": {"domainStrategy": "UseIPv6v4"}}}], "routing": {"domainStrategy": "AsIs", "rules": [{"inboundTag": ["api"], "outboundTag": "api", "type": "field"}, {"type": "field", "port": "443", "network": "udp", "outboundTag": "blocked"}, {"type": "field", "domain": ["www.gstatic.com"], "outboundTag": "direct"}, {"ip": ["geoip:cn"], "outboundTag": "blocked", "type": "field"}, {"outboundTag": "blocked", "protocol": ["bittorrent"], "type": "field"}, {"type": "field", "outboundTag": "vps-outbound-v4", "domain": ["ip.gs", "yg-kkk.com"]}, {"type": "field", "outboundTag": "vps-outbound-v6", "domain": ["api64.ipify.org", "yg-kkk.com"]}, {"type": "field", "outboundTag": "direct", "network": "udp,tcp"}]}, "stats": {}}
CONFIG
 cat > "$tmp/export.py" <<'SUBPY'
import json,sys,sqlite3,base64,time
from pathlib import Path
from urllib.parse import quote,urlencode
host,out=sys.argv[1:]
db=sqlite3.connect('file:/etc/x-ui-yg/x-ui-yg.db?mode=ro',uri=True)
db.row_factory=sqlite3.Row
nodes={}
for r in db.execute('select * from inbounds where enable=1'):
    if r['expiry_time'] and 0<r['expiry_time']<time.time()*1000:continue
    nodes[str(r['id'])]=dict(host=host,port=r['port'],protocol=r['protocol'],remark=r['remark'],settings=json.loads(r['settings']),stream=json.loads(r['stream_settings'] or '{}') or {})
src=Path('/var/lib/yg-naive/nodes.json')
if src.exists():
    for i,n in json.loads(src.read_text()).items():
        if n['enabled']:nodes[i]=dict(protocol='naiveproxy',transport=n.get('transport','dual'),stream={},settings={'user':n['user'],'pass':n['password']},remark=n['host'],host=n['host'],port=n['port'])
def enc(s):return base64.b64encode(s.encode()).decode()
def share(i,n):
    k=n['protocol'];s=n['settings'];st=n['stream'];h=n['host'];p=n['port'];name=n['remark'] or k+'-'+i[:6]
    net=st.get('network','tcp')
    tls=st.get('security','none')
    if k=='hysteria' and net=='hysteria' and tls=='tls':
        users=s.get('clients') or s.get('users') or []
        if len(users)!=1 or not users[0].get('auth'):return None
        return 'hysteria2://'+quote(users[0]['auth'],safe='')+'@'+h+':'+str(p)+'/?sni='+h+'#'+quote(name,safe='')
    if net not in ['tcp','raw','ws'] or tls not in ['tls','none','']:return None
    if net=='raw':net='tcp'
    path=st.get('wsSettings',{}).get('path','/')
    if k=='dokodemo-door':return None
    if k in ['vmess','vless','trojan']:
        if len(s.get('clients',[]))!=1:return None
        a=s['clients'][0];cred=a.get('id') or a.get('password')
        if a.get('flow') or not cred:return None
    elif k=='hysteria':return None
    elif k=='shadowsocks':
        if not s.get('password') or net!='tcp' or tls=='tls':return None
        cred=enc(s['method']+':'+s['password']).rstrip('=')
    elif k=='naiveproxy':cred=s['user']+':'+quote(s['pass'],safe='')
    else:
        if len(s.get('accounts',[]))!=1 or net!='tcp' or tls=='tls':return None
        u=s['accounts'][0];cred=quote(u['user'],safe='')+':'+quote(u['pass'],safe='')
    q=''
    if k=='vmess':
        url='vmess://'+enc(json.dumps(dict(v='2',ps=name,add=h,port=str(p),id=cred,aid='0',scy='auto',net=net,type='none',host=h,path=path,tls='tls' if tls=='tls' else '',sni=h)))
    else:
        if k in ('vless','trojan'):
            params=dict(type=net,security=tls or 'none')
            if k=='vless':params['encryption']='none'
            if tls=='tls':params['sni']=h
            if net=='ws':params['path']=path
            q='?'+urlencode(params)
        scheme={'naiveproxy':'naive+https','socks':'socks5','shadowsocks':'ss'}.get(k,k)
        url=f'{scheme}://{cred}@{h}:{p}{q}#'+quote(name,safe='')
    return url

def subscription(fmt):
    links=[];clash=[];sing=[]
    for i,n in nodes.items():
        try:url=share(i,n)
        except (KeyError,IndexError,TypeError):continue
        if not url:continue
        if n['protocol']=='naiveproxy':
            mode=n.get('transport','dual')
            if mode!='h3':links.append(url+'-H2')
            if mode!='h2':links.append(url.replace('naive+https://','naive+quic://',1)+'-H3')
            continue
        links.append(url)
        k=n['protocol'];s=n['settings'];st=n['stream']
        if k not in ['vmess','vless','trojan','shadowsocks','http','socks']:continue
        name=(n['remark'] or k)+'-'+i[:6]
        a=dict(name=name,type={'shadowsocks':'ss','socks':'socks5'}.get(k,k),server=n['host'],port=n['port'])
        b=dict(tag=name,type=k,server=n['host'],server_port=n['port'])
        if k in ['vmess','vless']:
            a['uuid']=b['uuid']=s['clients'][0]['id']
            if k=='vmess':a.update(alterId=0,cipher='auto');b.update(security='auto')
        elif k=='trojan':a['password']=b['password']=s['clients'][0]['password']
        elif k=='shadowsocks':
            a['cipher']=b['method']=s['method'];a['password']=b['password']=s['password']
        else:
            acc=s['accounts'][0]
            a['username']=b['username']=acc['user'];a['password']=b['password']=acc['pass']
            if k=='socks':b['version']='5'
        if k=='trojan' and st.get('security')!='tls':continue
        if st.get('security')=='tls':
            if k!='trojan':a.update(tls=True,servername=n['host'])
            b['tls']=dict(enabled=True,server_name=n['host'])
        if st.get('network')=='ws':
            a['network']='ws';a['ws-opts']={'path':st['wsSettings']['path']}
            b['transport']=dict(type='ws',path=a['ws-opts']['path'])
        clash.append(a);sing.append(b)
    if fmt=='clash':return json.dumps(dict(proxies=clash),ensure_ascii=False)
    if fmt=='sing':return json.dumps(dict(outbounds=sing),ensure_ascii=False)
    return enc('\n'.join(links))

for fmt in ('base64','sing','clash'):Path(out,fmt).write_text(subscription(fmt))
SUBPY
 /usr/bin/python3 -I -m py_compile "$tmp/manager.py" "$tmp/export.py"
 install -m644 "$tmp/manager.py" "$tmp/ui.html" "$tmp/template.json" "$tmp/export.py" "$home/"
 id ygbuild >/dev/null 2>&1 || useradd -r -U -M -d /var/cache/yg-build -s /usr/sbin/nologin ygbuild
 install -d -m755 -o ygbuild -g ygbuild /var/cache/yg-build
 install -d -m755 /var/lib/yg-maint
 /usr/bin/python3 -I -m py_compile "$tmp/maint.py"
 install -m644 "$tmp/maint.py" "$tmp/maint.html" "$home/"
 cat >/etc/systemd/system/yg-maint.service <<'UNIT'
[Unit]
Description=Local X-UI maintenance
After=network.target
[Service]
RuntimeDirectory=yg-maint
ExecStart=/usr/bin/python3 -I /opt/yg-naive/maint.py serve
Restart=on-failure
RestartSec=3
PrivateTmp=yes
NoNewPrivileges=yes
UMask=0022
[Install]
WantedBy=multi-user.target
UNIT
 chmod 644 /etc/systemd/system/yg-maint.service
 systemctl daemon-reload
 systemctl enable yg-maint
 systemctl restart yg-maint
}
subscriptions(){
 readconf
 /usr/bin/python3 -I "$home/export.py" "$domain" "$tmp"
 install -d -m750 -g ygnaive "$conf/sub"
 if [[ ! -s $conf/sub/token ]];then openssl rand -hex 24 > "$tmp/token"; install -m640 -g ygnaive "$tmp/token" "$conf/sub/token";fi
 for fmt in base64 clash sing;do
   install -m640 -g ygnaive "$tmp/$fmt" "$conf/sub/$fmt"
   link="https://$domain:$port/$path/sub/$(cat "$conf/sub/token")/$fmt"
   echo "$fmt $link"
   qrencode -t ANSIUTF8 "$link"
 done
}
manage(){
 readconf
 echo '1. 修改用户名密码   2. 修改端口和路径   3. 随机路径（2、3 均恢复默认监听和域名证书）'
 read -rp '选择 ' option
 case $option in
  1) credentials;;
  2) askentry;;
  3) path=$(openssl rand -hex 8);;
  *) return;;
 esac
 b=$(mktemp -d /root/xui-settings-XXXXXXXX)
 echo "备份 $b"
 systemctl stop yg-naive x-ui
 cp -a "$db" "$conf/settings" /etc/systemd/system/yg-naive.service "$b/"
 if [[ $option != 1 ]]; then
   listen=127.0.0.1
   for f in /var/lib/yg-naive/entry-{live,draft,trial}.json;do
    if [[ -f $f ]];then mv "$f" "$b/";fi
   done
 fi
 if ! (set -e; configure);then
   for f in "$b"/entry-*.json;do
    if [[ -f $f ]];then cp -a "$f" /var/lib/yg-naive/;fi
   done
   systemctl stop yg-naive x-ui
   cp -a "$b/x-ui-yg.db" "$db"
   cp -a "$b/settings" "$conf/"
   cp -a "$b/yg-naive.service" /etc/systemd/system/
   systemctl daemon-reload; systemctl start x-ui yg-naive;return 1
 fi
}
update_panel(){
 local latest="$tmp/latest" line next
 [[ -s $conf/settings ]] || { echo '尚未安装，请先选择菜单 1';return 1; }
 if ! command -v curl >/dev/null || [[ ! -s /etc/ssl/certs/ca-certificates.crt ]];then ensure_dependencies;fi
 echo "当前脚本 V$SCRIPT_VERSION，正在检查 GitHub 主分支"
 local api=https://api.github.com/repos/feifei200x/x-ui-yg-naive/contents/install.sh
 local -a flags=(-fsSL --connect-timeout 12 --max-time 60 --proto '=https' --proto-redir '=https' -H 'Cache-Control: no-cache')
 if ! curl "${flags[@]}" -H 'Accept: application/vnd.github.raw+json' "$api?ref=main&ts=$(date +%s)" -o "$latest";then
   echo 'GitHub API 暂不可用，改用备用下载地址，结果可能受缓存影响'
   curl "${flags[@]}" --retry 2 "$url?update=$(date +%s)" -o "$latest"
 fi
 bash -n "$latest"
 line=$(grep -E '^readonly SCRIPT_VERSION=[0-9]+\.[0-9]+\.[0-9]+$' "$latest") || {
   echo '下载内容缺少有效脚本版本，停止更新';return 1
 }
 next=${line#*=}
 [[ $next != *$'\n'* ]] || { echo '版本信息重复';return 1; }
 echo "下载版本 V$next"
 if ! printf '%s\n' "$SCRIPT_VERSION" "$next" | LC_ALL=C sort -V -C; then
   echo '下载版本低于当前版本，已阻止降级，请稍后重试';return 1
 fi
 if cmp -s "$latest" /usr/bin/x-ui && grep -Fxq "SCRIPT_VERSION = b\"V$next\"" "$home/manager.py" && systemctl is-active --quiet yg-naive;then
   echo "脚本与网页扩展已是 V$next，无需重启";return 0
 fi
 bash "$latest" upgrade
 cmp -s "$latest" /usr/bin/x-ui && grep -Fxq "SCRIPT_VERSION = b\"V$next\"" "$home/manager.py" || {
   echo '更新后脚本与网页扩展版本不一致，请检查安装日志';return 1
 }
 echo "更新成功，脚本与网页扩展 V$next"
}
case ${1:-menu} in
 6|update) update_panel;exit;;
 version|--version) echo "X-ui-yg: V$SCRIPT_VERSION";exit;;
 geo-update) readconf; ensure_dependencies; geo_update; systemctl try-restart yg-naive;exit;;
 deps) ensure_dependencies;exit;;
 deps-check) ensure_dependencies check;exit;;
 install) install_yg;exit;;
 cert) readconf;certs;exit;;
 check) readconf;health;exit;;
 upgrade)
   ensure_dependencies; readconf; setup_xray_workspace upgrade; resources; install -m755 "$self" /usr/bin/x-ui.new; mv -f /usr/bin/x-ui.new /usr/bin/x-ui
   systemctl restart yg-naive;health;exit;;
 menu) ;;
 *) exit 2;;
esac
banner
green ' 1. 一键安装 x-ui'
green ' 2. 卸载 x-ui（备份后移除）'
white '----------------------------------------------------------------------------------'
green ' 4. 变更 x-ui 面板设置【用户名密码、登录端口、根路径、还原入口】'
green ' 5. 关闭、启动、重启 x-ui'
green ' 6. 更新 x-ui 管理脚本和网页扩展'
white '----------------------------------------------------------------------------------'
green ' 7. 更新并查看聚合通用节点、clash-meta 与 sing-box 订阅链接'
green ' 8. 查看 x-ui 运行日志'
green ' 9. 一键原版 BBR+FQ 加速'
green '10. 管理 ACME 域名证书'
green '13. 刷新 IP 配置及参数显示'
green '14. 脚本说明'
green '15. 检查及升级 Xray 核心'
green '16. 编译升级 NaiveProxy 核心与 Go'
green '17. 一键检查并升级全部核心'
green '18. 核心备份、回退及配置验证'
green '19. 检查系统依赖并自动补装'
green ' 0. 退出脚本'
white '~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~'
echo "系统 $(. /etc/os-release; echo "$PRETTY_NAME")  架构 $(uname -m)  TCP $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo 未知)"
echo "本机地址 $(hostname -I 2>/dev/null || echo 未知)"
if [[ -s $conf/settings ]];then
 if ! readconf 2>/dev/null;then
   echo "无法读取当前入口，请先选择 19 检查依赖，或检查配置文件"
 else
 echo "x-ui 状态 $(systemctl is-active x-ui)   自启 $(systemctl is-enabled x-ui)  NaiveProxy 管理 $(systemctl is-active yg-naive)"
 echo "Xray $(pgrep -u ygcore -f 'bin/xray-linux-' >/dev/null && echo 运行中 || echo 未运行)"
 echo "登录地址 https://$domain:$port/$path/"
 echo "NaiveProxy https://$domain:$port/$path/xui/naive"
 fi
else echo 'x-ui 未安装';fi
read -rp '请输入菜单编号 ' answer
case "$answer" in
 1) install_yg;;
 2)
  readconf
  read -rp '将停止面板和全部节点，输入 YES 备份并卸载 ' ok
  [[ $ok == YES ]] || exit 0
  b=$(mktemp -d /root/xui-yg-backup-XXXXXXXX)
  systemctl disable --now yg-maint yg-naive x-ui
  for f in /etc/letsencrypt/renewal-hooks/deploy/81-yg-naive /etc/systemd/system/{yg-naive,x-ui,yg-maint}.service /etc/systemd/system/x-ui.service.d/yg-xray-workspace.conf /var/cache/xui-switch /var/lib/yg-maint /var/cache/yg-build /usr/bin/x-ui "$home" "$app" "$conf" /etc/x-ui-yg /var/lib/yg-naive;do
   if [[ -e $f ]];then mkdir -p "$b$(dirname "$f")";mv -T "$f" "$b$f";fi
  done
  systemctl daemon-reload; echo "保留 Certbot 和备份 $b";;
 4) manage;;
 5) read -rp '1 启动  2 停止  3 重启 ' a;case "$a" in 1) systemctl start x-ui yg-naive;;2) systemctl stop yg-naive x-ui;;3) systemctl restart x-ui yg-naive;;esac;;
 6) update_panel;;
 7) subscriptions;;
 8) journalctl -u x-ui -u yg-naive -n 60 --no-pager;;
 9) read -rp '将修改系统 TCP 拥塞控制和默认队列，继续？[y/N] ' a
   if [[ $a == y ]];then modprobe tcp_bbr; printf '%s\n' net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr > /etc/sysctl.d/91-xui-yg-bbr.conf;sysctl -p /etc/sysctl.d/91-xui-yg-bbr.conf;fi;;
 10) readconf;certs;certbot certificates --cert-name "$domain"
     read -rp '1 续期演练  2 检查并续期  回车退出 ' choice
     case "$choice" in 1) /usr/bin/python3 -I "$home/maint.py" test;;2) /usr/bin/python3 -I "$home/maint.py" renew;;esac;;
 15|16|17|18)
    ctl(){ /usr/bin/python3 -I "$home/maint.py" "$@"; }
    ctl check
    version=
    case "$answer" in
     15) read -rp '填写 Xray 版本（如 v26.12.22），回车使用最新稳定版 ' version; op=xray;;
     16) read -rp '1 编译升级 Caddy 和插件  2 安装或更新 Go  回车退出 ' choice
         case "$choice" in 1) op=caddy;;2) op=go;;*) exit;;esac;;
     17) op=all;;
     18) read -rp '1 备份两个核心  2 回退 Xray  3 回退 Caddy  4 验证配置 ' choice
         case "$choice" in 1) op=backup;;2) op=back-xray;;3) op=back-caddy;;4) op=validate;;*) exit;;esac;;
    esac
    read -rp "确认执行 $op $version？切换可能中断节点，备份会覆盖旧备份 [y/N] " yes
    if [[ $yes == y ]];then ctl "$op" "$version";fi;;

 13) exec bash "$self";;
 14) echo 'https://github.com/feifei200x/x-ui-yg-naive  |  上游 https://github.com/yonggekkk/x-ui-yg';;
 19) ensure_dependencies;;
 0) exit;;
 *) echo '无效编号';exit 2;;
esac
