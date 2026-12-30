#!/usr/bin/env bash
# x-ui-yg-naive | feifei200x | independent add-on for yonggekkk/x-ui-yg
set -euo pipefail
umask 077
cd /root
[[ $EUID = 0 ]] || { echo "请用 root 运行"; exit 1; }
home=/opt/xui-naive
service=xui-naive.service
case $(uname -m) in
 x86_64) arch=amd64; digest=9e4cfe86a7a12bd6cb4fb3641be850da2bcb4534a4797d307801bda530dd8974;;
 aarch64) arch=arm64; digest=e17517d2410e3667c16155f5e628b858d3e0ac49cc0abb8f234b65fd98387afd;;
 *) echo "仅支持 amd64 / arm64"; exit 1;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
case ${1:-install} in
 status) systemctl status "$service" --no-pager; exit;;
 remove) systemctl disable --now "$service"; rm -f /etc/systemd/system/xui-naive.service; systemctl daemon-reload; echo '已停用并移除扩展服务，保留数据和程序。'; exit;;
 check)
   mode=${2:-xray}
   src=${3:-/usr/local/x-ui/bin/config.json}
   [[ $mode == xray || $mode == v2ray ]] || exit 2
   [[ $src == /* ]] || { echo '请使用绝对路径'; exit 2; }
   /usr/bin/python3 "$home/compat.py" "$mode" "$src" > "$work/check.json"
   if [[ $mode == xray ]]; then
     bin=${4:-/usr/local/x-ui/bin/xray-linux-$arch}
     ver=$("$bin" version | awk 'NR==1{print $2}')
     [[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $(printf '%s\n' 26.12.22 "$ver" | sort -V | head -1) == 26.12.22 ]] || { echo "需要 Xray 26.12.22 或更高版本校验 firewall"; exit 1; }
     echo "Xray $ver"
     "$bin" run -test -c "$work/check.json"
   else
     bin=${4:-v2ray}
     "$bin" version
     "$bin" test -c "$work/check.json"
   fi
   out=$(mktemp /root/"$mode"-checked-XXXXXX.json)
   cp "$work/check.json" "$out"
   echo "已生成校验副本 $out，未覆盖原配置。"
   exit;;
 install) ;;
 *) echo 'install | status | check xray|v2ray [绝对配置路径] [内核路径] | remove'; exit 2;;
esac
[[ -d /run/systemd/system ]] || { echo "需要 systemd"; exit 1; }
if ! /usr/bin/python3 -c 'import aiohttp' 2>/dev/null || ! command -v curl >/dev/null; then
 apt-get update
 apt-get install -y python3 python3-aiohttp curl ca-certificates
fi
if [[ ! -x /usr/local/x-ui/x-ui ]]; then
 read -rp '未安装 x-ui-yg。现在下载并进入甬哥原安装菜单？选择 1 安装，退出后继续 [y/N] ' ans
 [[ $ans == y ]] || exit 1
 curl -fsSL --retry 3 https://raw.githubusercontent.com/yonggekkk/x-ui-yg/main/install.sh -o "$work/yg.sh"
 bash "$work/yg.sh"
fi
systemctl is-active --quiet x-ui || { echo "请先启动 x-ui，再重新运行"; exit 1; }
read -rp '原面板端口（不是节点端口） ' panel
read -rp '原面板路径，例如 /abc/，根目录直接回车 ' path
read -rp '原面板启用了 HTTPS？[y/N] ' https
read -rp '扩展本机端口 [17500] ' port
port=${port:-17500}
path=${path#/}; path=${path%/}
base=/
if [[ -n $path ]]; then base="/$path/"; fi
[[ $base =~ ^/[a-zA-Z0-9_/-]*$ && $panel =~ ^[1-9][0-9]{0,4}$ && $port =~ ^[1-9][0-9]{3,4}$ ]] || { echo '端口或路径格式不正确'; exit 1; }
((panel<=65535 && port>=1024 && port<=65535 && port!=panel)) || exit 1
target=http://127.0.0.1:$panel
if [[ $https == y ]]; then
 read -rp '原面板证书对应的域名或 IPv4（需能从本机访问，证书需受系统信任） ' host
 [[ $host =~ ^[a-zA-Z0-9.-]+$ ]] || exit 1
 target=https://$host:$panel
fi
curl --noproxy '*' -fsS --max-time 10 "$target$base" -o /dev/null || { echo '无法访问原面板，检查端口、证书和路径'; exit 1; }
curl -fsSL --retry 3 "https://gitlab.com/rwkgyg/naiveproxy-yg/raw/main/caddy2-naive-linux-$arch.tar.gz" -o "$work/caddy.tgz"
echo "$digest  $work/caddy.tgz" | sha256sum -c -
tar -xzf "$work/caddy.tgz" -C "$work" caddy
chmod 755 "$work/caddy"
"$work/caddy" list-modules | grep -Fx http.handlers.forward_proxy
cat > "$work/manager.py" <<'PYMANAGER'
import asyncio, json, os, re, secrets, html, sys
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
origin='http://127.0.0.1:'+port
nodes=json.loads(STATE.read_text()) if STATE.exists() else {}
processes={}
lock=asyncio.Lock()
domain=r'(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}'
def check(ok,msg):
    if not ok: raise ValueError(msg)

def validate(d):
    check(re.fullmatch(domain,d['host']),'请填写有效域名')
    check(1<=d['port']<=65535 and d['port'] not in (80,int(port),urlsplit(target).port),'端口无效或已保留')
    check(re.fullmatch(r'[A-Za-z0-9_.-]{1,48}',d['user']),'用户名限英文、数字、点、横线和下划线')
    check(re.fullmatch(r'[A-Za-z0-9_@.+!-]{12,96}',d['password']),'密码需 12–96 位，可用英文数字和 _@.+!-')
    check(d['mode'] in ['local','frame','redirect'],'展示类型错误')
    check(0<len(d['title'])<=80 and len(d['body'])<=2000,'标题或正文长度不正确')
    if d['mode']!='local':
        u=urlsplit(d['url'])
        check(re.fullmatch(r"https://[A-Za-z0-9./_?&=%~:+-]{1,500}",d['url']) and
              re.fullmatch(domain,u.hostname or '') and u.hostname!=d['host'] and u.port in (None,443),'请填写其他网站的 HTTPS 地址')
    check(d['tls'] in ('auto','files'),'证书类型错误')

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
    config=DATA/(i+'.Caddyfile')
    config.write_text(f'''{{
    admin off
    auto_https disable_redirects
}}
https://:{p}, https://{h}:{p} {{
    {tls}
    route {{
        forward_proxy {{
            basic_auth {d['user']} {d['password']}
            hide_ip
            hide_via
            probe_resistance
        }}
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
        proc=processes[i]=await asyncio.create_subprocess_exec(CADDY,'run',*opts)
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
        if op!='list':
            check(op in ('save','toggle','delete','share','restart') and (old or (not i and op=='save')),'操作无效')
            if op=='share':
                link='naive+https://{}:{}@{}:{}'.format(quote(old['user'],safe=''),quote(old['password'],safe=''),old['host'],old['port'])
                return {'link':link}
            i=i or secrets.token_hex(10)
            d=dict(old or {})
            if op=='save':
                d.update({k:str(a[k]).strip() for k in ('host','user','title','body','mode','url','tls')})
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
        return {'nodes':[dict({k:v for k,v in x.items() if k!='password'},id=i,running=running(i)) for i,x in nodes.items()]}

async def route(r):
    if r.headers.get("Host")!='127.0.0.1:'+port: raise web.HTTPForbidden()
    path=r.path
    api=base+'xui/naive'
    session=r.app['http']
    if path in (api,api+'/api'):
        async with session.post(target+base+'xui/inbound/list',headers={'Cookie':r.headers.get('Cookie','')},allow_redirects=False) as res:
            if res.status!=200 or res.content_type!='application/json' or (await res.json()).get('success') is not True:
                raise web.HTTPForbidden(text='请先登录原面板')
        headers={'Cache-Control':'no-store','X-Frame-Options':'DENY','Referrer-Policy':'no-referrer'}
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
    async with session.request(r.method,URL(target+r.raw_path,encoded=True),headers=h,data=await r.read(),allow_redirects=False) as res:
        data=await res.read()
        if res.content_type=='text/html' and path.startswith(base+'xui/'):
            marker=f'<a-menu-item key="{base}xui/inbounds">'.encode()
            item=f'<a-menu-item key="{api}"><a-icon type="global"></a-icon><span>NaiveProxy</span></a-menu-item>'.encode()
            data=data.replace(marker,item+marker)
        out=web.Response(body=data,status=res.status)
        for k,v in res.headers.items():
            if k.lower() not in skip|{'content-encoding','etag'}:
                out.headers.add(k,v.replace(target,origin) if k.lower()=='location' else v)
        return out

async def start(app):
    app['http']=ClientSession(cookie_jar=DummyCookieJar(),trust_env=False)
    for i,d in nodes.items():
        try: await apply(i,d)
        except Exception: print('节点启动失败',i,flush=True)

async def close(app):
    await app['http'].close()
    for i in list(processes): await stop(i)

if __name__=='__main__':
    app=web.Application(client_max_size=64*1024**2)
    app.router.add_route('*','/{tail:.*}',route)
    app.on_startup.append(start)
    app.on_cleanup.append(close)
    web.run_app(app,host='127.0.0.1',port=int(port),access_log=None)
PYMANAGER
cat > "$work/compat.py" <<"PYCOMPAT"
import sys,json
mode=sys.argv[1]
a=json.load(open(sys.argv[2]))
def refuse(message):
    sys.exit('无法无损转换，停止输出。'+message)
for x in a.get('outbounds',[]):
    p=x['protocol']
    settings=x.get('settings') or {}
    s=x.get('streamSettings',{}).get('sockopt',{})
    if mode=='xray':
        if p=='blackhole' and not settings:
            x.update(protocol='freedom',settings={'firewall':[{'action':'block'}]})
        if p=='socks' and 'servers' in settings:
            items=settings['servers']
            if len(items)!=1 or len(settings)!=1 or 'users' in items[0]:
                refuse('仅支持单个无认证 SOCKS 出站')
            x['settings']=items[0]
        if 'proxySettings' in x:
            proxy=x.pop('proxySettings')
            if set(proxy)-{'tag','transportLayer'} or 'dialerProxy' in s or proxy.get('transportLayer') is False:
                refuse('请核对链式代理设置')
            x.setdefault('streamSettings',{}).setdefault('sockopt',{})['dialerProxy']=proxy['tag']
    elif mode=='v2ray':
        if p=='wireguard' or settings.get('firewall'):
            refuse('此模板含 Xray 专用 WireGuard 或 firewall，请使用 Xray')
        if p=='socks' and 'address' in settings:
            if set(settings)-{'address','port'}: refuse('请核对 SOCKS 用户配置')
            x['settings']={'servers':[settings]}
        if 'dialerProxy' in s:
            if 'proxySettings' in x: refuse('存在两套代理设置')
            x['proxySettings']={'tag':s.pop('dialerProxy'),'transportLayer':True}
    else: refuse('请选择 xray 或 v2ray')
print(json.dumps(a,ensure_ascii=False,indent=2))
PYCOMPAT
cat > "$work/ui.html" <<"HTMLUI"
<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>NaiveProxy · x-ui-yg</title>
<style>
*{box-sizing:border-box}body{margin:0;color:#142942;background:#f2f5f9;font:15px/1.6 system-ui}header{background:#001529;padding:18px 5%;color:white}a{color:inherit;text-decoration:none}main{max-width:1180px;margin:40px auto;padding:0 4%}section,dialog{border:none;background:white;border-radius:12px;padding:20px;box-shadow:0 4px 18px #1429420b}section{overflow:auto}dialog{width:min(94%,600px);max-height:92vh;color:inherit}dialog::backdrop{background:#00152980}h1,h2{margin:8px 0}small,p{color:#60748b}button,input,textarea,select{font:inherit;padding:7px 12px;border:1px solid #d6e0ea;border-radius:6px;background:white;color:inherit}button{cursor:pointer;color:#1668bb;margin:3px}button:hover{background:#e5f3ff}.primary,.primary:hover{color:white;background:#1677ff}input,select,textarea{width:100%;margin:4px 0 10px}input[type=checkbox]{width:auto}table{border-collapse:collapse;width:100%;white-space:nowrap}td,th{text-align:left;padding:14px 8px;border-bottom:1px solid #ecf0f3}th{color:#60748b}.bar{display:flex;align-items:center;justify-content:space-between;gap:14px}.bar>*{flex:1}.bar button{flex:none}.danger{color:#c53434}#notice{color:#9e4c04}
</style>
<header><a href="inbounds">← x-ui-yg　/　节点列表</a>　　NaiveProxy</header>
<main><div class="bar"><h1>NaiveProxy</h1><button onclick="refresh()">刷新</button><button class="primary" onclick="edit()">＋ 添加节点</button></div>
<p>使用独立 Caddy 服务。每个节点独占一个端口，启用后请确认域名解析、证书与防火墙。</p>
<section><table><thead><tr><th>节点地址</th><th>用户</th><th>运行状态</th><th>展示网页</th><th>操作</th></tr></thead><tbody id="rows"></tbody></table><p id="notice"></p></section>
<dialog id="modal"><form id="form"><h2 id="heading"></h2>
<div class="bar"><label>域名<input name="host" required placeholder="node.example.org"></label><label>端口<input name="port" type="number" min="1" max="65535" required value="443"></label></div>
<div class="bar"><label>用户名<input name="user" required autocomplete="off"></label><label>密码<input name="password" type="password" autocomplete="new-password" placeholder="新增留空自动生成，编辑留空保留"></label></div>
<label>证书<select name="tls"><option value="auto">自动申请（建议使用 443）</option><option value="files">已有证书 /etc/xui-naive/certs/域名.crt 和 .key</option></select></label>
<label>伪装展示网页<select name="mode" onchange="fields()"><option value="local">本地自定义页面</option><option value="frame">嵌入外站，保留当前网址</option><option value="redirect">302 跳转到外站</option></select></label>
<label>页面标题<input name="title" value="Welcome" maxlength="80" required></label>
<label id="copytext">正文<textarea name="body" maxlength="2000" rows="3">欢迎访问本站。</textarea></label>
<label id="external">HTTPS 展示网址<input name="url" placeholder="https://example.org/"><small>仅使用获得授权的站点。外站禁止嵌入时请选择跳转。</small></label>
<div class="bar"><label><input type="checkbox" name="enabled" checked> 启用节点</label><button type="button" onclick="modal.close()">取消</button><button class="primary">保存并应用</button></div></form></dialog>
<dialog id="shareBox"><h2>客户端链接</h2><p>包含密码，请妥善保管。</p><textarea id="link" readonly rows="4"></textarea><button onclick="navigator.clipboard.writeText(link.value).then(()=>this.textContent='已复制').catch(()=>link.select())">复制链接</button><button onclick="shareBox.close()">关闭</button></dialog></main>
<script>
const f=document.querySelector('#form'),el=f.elements,modal=document.querySelector('#modal'),rows=document.querySelector('#rows'),link=document.querySelector('#link'),shareBox=document.querySelector('#shareBox')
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
 current=n.id||'';f.reset()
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
 for(const v of [n.host+':'+n.port,n.user,n.running?'运行中':n.enabled?'异常':'停用',{local:'本地',frame:'嵌入',redirect:'跳转'}[n.mode]])tr.insertCell().textContent=v
 const actions=tr.insertCell()
 for(const [op,label] of Object.entries({edit:'编辑',toggle:n.enabled?'停用':'启用',restart:'重载',share:'分享',preview:'预览',delete:'删除'})){
 const b=document.createElement('button');actions.append(b);b.textContent=label
 if(op==='delete')b.className='danger'
 b.onclick=async()=>{
 try{
 if(op==='edit')return edit(n)
 if(op==='preview')return window.open('https://'+n.host+':'+n.port+'/','_blank','noopener,noreferrer')
 if(op==='delete'&&!confirm('删除 '+n.host+':'+n.port+'？'))return
 b.disabled=true
 const d=await api(op,{id:n.id})
 if(op==='share'){link.value=d.link;shareBox.showModal();return}
 await refresh()
 }catch(e){alert(e.message)}finally{b.disabled=false}
 }
 }
 }
 }catch(e){document.querySelector('#notice').textContent=e.message}
}
shareBox.onclose=()=>{link.value='';shareBox.querySelector('button').textContent='复制链接'}
f.onsubmit=async e=>{
 e.preventDefault();const b=f.querySelector('.primary');b.disabled=true
 try{await api('save',{...Object.fromEntries(new FormData(f)),id:current,enabled:el.enabled.checked});modal.close();await refresh()}
 catch(err){alert(err.message)}finally{b.disabled=false}
}
refresh()
</script></html>
HTMLUI
/usr/bin/python3 -m py_compile "$work/manager.py" "$work/compat.py"
id xui-naive >/dev/null 2>&1 || useradd --system --user-group -d /var/lib/xui-naive -s /usr/sbin/nologin xui-naive
install -d -m755 "$home" /etc/xui-naive
install -d -m750 -g xui-naive /etc/xui-naive/certs
install -m755 "$work/caddy" "$home/caddy.next"
mv -f "$home/caddy.next" "$home/caddy"
install -m644 "$work/manager.py" "$work/compat.py" "$work/ui.html" "$home/"
cat > /etc/systemd/system/xui-naive.service <<UNIT
[Unit]
Description=NaiveProxy web extension for x-ui-yg
After=network-online.target x-ui.service
Wants=network-online.target
[Service]
User=xui-naive
Group=xui-naive
StateDirectory=xui-naive
StateDirectoryMode=0700
WorkingDirectory=/var/lib/xui-naive
Environment=HOME=/var/lib/xui-naive
ExecStart=/usr/bin/python3 $home/manager.py $target $base $port
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
UMask=0077
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
chmod 644 /etc/systemd/system/xui-naive.service
systemctl daemon-reload
systemctl enable "$service"
systemctl restart "$service"
for n in {1..60}; do
 if systemctl is-active --quiet "$service" && curl -fsS --noproxy '*' --max-time 3 "http://127.0.0.1:$port$base" -o /dev/null 2>/dev/null; then
   echo "在电脑终端运行 ssh -N -L 127.0.0.1:$port:127.0.0.1:$port root@你的服务器地址"
   echo "浏览器打开 http://127.0.0.1:$port$base 使用原面板账号登录"
   exit 0
 fi
 sleep 1
done
echo '启动检查失败，请查看 journalctl -u xui-naive -n 40'
exit 1
