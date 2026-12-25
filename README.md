<p align="center">
  <img src="docs/assets/banner.jpg" alt="GoldCage 的形象：关在金色鸟笼里的橙发少女「Claude 大小姐 · 金丝笼」" width="100%">
</p>

<h1 align="center">GoldCage · 金丝笼</h1>

<p align="center">
  <b>给 Claude 一只金丝笼。</b>在 Docker 里运行的隔离 Linux 桌面，预装 Claude 桌面版、Claude Code 和 Chrome。<br>
  全部流量经宿主机代理，代理一断就断网；每台安装身份随机；一台电脑可以多开。
</p>

<p align="center">
  <a href="LICENSE"><img alt="许可：PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-b03a2e"></a>
  <img alt="宿主机：macOS / Windows" src="https://img.shields.io/badge/host-macOS%20%7C%20Windows-5c1022">
  <img alt="架构：arm64 / amd64" src="https://img.shields.io/badge/arch-arm64%20%7C%20amd64-5c1022">
  <img alt="运行在 Docker Desktop" src="https://img.shields.io/badge/runs%20on-Docker%20Desktop-c9a24a">
</p>

<p align="center">
  <a href="#快速部署">快速开始</a> ·
  <a href="docs/architecture.md">技术架构</a> ·
  <a href="#一机多开多个账号">一机多开</a> ·
  <a href="docs/architecture.md#10-安全模型与已知限制">已知限制</a> ·
  <a href="https://jidouqie.github.io/goldcage/">项目主页</a>
</p>

> [!IMPORTANT]
> **本方案免费、源码公开。** 作者 **jidouqie**，欢迎抖音关注 **「吉豆茄」**。

<table>
<tr>
<td width="33%" valign="top"><b>开箱即用</b><br>Claude 桌面版、Claude Code、Chrome 和 Claude in Chrome 插件全部预装，桌面上一键升级。</td>
<td width="33%" valign="top"><b>只走代理</b><br>sing-box TUN 接管全部流量和 DNS，没有直连出口；代理断开就断网，不会退回直连暴露真实 IP。</td>
<td width="33%" valign="top"><b>环境统一</b><br>洛杉矶时区、美区英文环境，Chrome 锁定英文；容器里看不到真机的 Wi‑Fi、蓝牙和硬件信息。</td>
</tr>
<tr>
<td valign="top"><b>每台身份随机</b><br>主机名、硬件身份、machine-id 首次启动时随机生成，像真实的商用电脑，之后不再变化。</td>
<td valign="top"><b>一机多开</b><br>每套有独立的端口、数据卷和上游代理，可以各登录一个账号。</td>
<td valign="top"><b>重活交回宿主机</b><br>可选的 hostrun 把编译、转码等重任务交给宿主机执行，发挥真机性能。</td>
</tr>
</table>

> [!NOTE]
> GoldCage 防的是 Claude 和它打开的网页通过常见途径读到你电脑的硬件、网络和地区特征，它不是防御恶意代码的沙箱。开启 hostrun 后，容器对宿主机有完整的 shell 权限；网页桌面默认不需要登录。部署前请先读 [已知限制](docs/architecture.md#10-安全模型与已知限制)。

## 为什么选择 GoldCage（对比传统虚拟机）

传统方案通常把 Claude 塞进 Parallels / VMware / UTM 等完整虚拟机里，但存在三个老大难问题：**磁盘与内存占用极大、无法发挥宿主机真实硬件性能、且容易因手动装中文环境/代理配置疏漏暴露环境特征**。GoldCage 从架构上解决了这三点：

| 维度 | 传统虚拟机方案 | GoldCage（Docker 隔离大脑 + 宿主机身体） |
|---|---|---|
| **空间与内存占用** | 动辄占用 30–60 GB 磁盘，且常驻切走大块内存 | 镜像仅 ~5.7 GB，CPU/内存按需动态占用，空闲极低，数据卷 `external: true` 防误删 |
| **算力与硬件性能** | 受限于虚拟化层，编译、渲染、本地工具严重缩水 | 通过内置 `hostrun` + 目录映射（`/workspace/*`、`/skills`），重活直接交给物理机 100% 满血跑 |
| **网络与 DNS 防泄漏** | 依赖手工设代理，易遗漏裸 TCP/UDP/DNS 或分流直连 | 独立 `sing-box` TUN 透明网关接管全流量与远端 DoH，无明文代理变量，**宿主机断代理自动硬断流（Kill-Switch）** |
| **环境纯净度** | 容易残留中文输入法、浏览器同步中文、错误时区 | 锁死 `America/Los_Angeles` / `en_US.UTF-8`、无输入法进程、Chrome 策略锁纯英文并禁偏好同步、无真机 DMI/MAC/WiFi/蓝牙、每台独立随机的主机名、硬件身份和 `machine-id` |
| **开箱即用与维护** | 手工装桌面版、CLI、插件，升级繁琐 | 预装 Claude Desktop + Claude Code + Claude Duet + Chrome 官方插件，一键 `Update Claude` 全家桶同步升级 |

## 特性一览

- **开箱即用的 Claude 全家桶**
  - **Claude Desktop**：官方 Linux 桌面端（支持 `arm64` / `amd64`）
  - **Claude Code CLI**：原生命令行版，预置 `Claude Code (Chrome)` 桌面快捷方式
  - **Claude Duet**：桌面独立 Web App 入口（`https://claude.ai/duet`）
  - **Google Chrome + 官方 Claude 插件**：通过 Chrome 托管策略（`ExtensionInstallForcelist`）自动预装官方 **Claude in Chrome** 插件（`fcoeoabgfenejglbffodgkkbkcdhcgfn`）并随 Chrome 自动保持最新
  - **一键升级（`Update Claude`）**：桌面图标 / 应用菜单 / 终端 `box-update` 同步检查升级 Claude Desktop、Claude Code CLI、Chrome 及插件托管策略
- **零泄漏透明全局代理 + 断流保护（Kill-Switch）**
  - 独立 `net` sidecar（`sing-box` TUN）接管全部出站流量与 DoH DNS，容器内无需暴露明文 `HTTP_PROXY` 环境变量
  - 强制锁死 `/etc/resolv.conf` 走 `tun0` 远端 DoH，防止裸 DNS 泄漏
  - 无 `direct` 兜底出站：宿主机代理异常中断时，容器直接断网，**不会回退直连泄露真实 IP**
  - `desktop` 容器本身无 `NET_ADMIN` / `SYS_ADMIN` / `SYS_TIME` 权限，即便容器内使用 `sudo` 也无法改路由、绕过代理或篡改系统时钟
- **环境与显示优化**
  - 默认固定美国洛杉矶时区与美区英文环境（`America/Los_Angeles` / `en_US.UTF-8`）
  - 每台安装首次启动时随机生成主机名、硬件身份（厂商、型号、序列号、UUID）和 `machine-id`：取值像真实的商用电脑，存在数据卷里不再变化，不同安装之间互不相同
  - 桌面会话启动前清掉容器配置用的环境变量，桌面里的程序看到的是普通桌面的环境
  - 针对 macOS Retina 屏与本机回环优化：原生 2x HiDPI 物理像素（`BOX_SCALE=2`，1080p 屏可改为 `1`）+ 浏览器原生光标 + 多线程 x264 4:4:4 编码 `60fps`（滚动帧间压缩更跟手）
- **一机多开**：同一台电脑可以同时运行多套，每套有独立的端口、数据卷（可以各登录一个账号）、主机名、硬件身份和上游代理，见下文"一机多开"

---

## 目录结构

```text
goldcage/
├─ compose.yaml                 容器编排（net 透明代理网关 + desktop 桌面）
├─ compose.dmi.yaml             DMI 硬件信息伪造覆盖层（按需自动启用）
├─ LICENSE                      许可证：PolyForm Noncommercial 1.0.0（禁止商用）
├─ .env.example                 环境变量模板（复制为 .env 使用）
├─ proxy/
│  ├─ sing-box.json.example     sing-box 透明代理配置模板（复制为 sing-box.json）
│  └─ resolv.conf               只读 DNS 配置（配合 tun0 走远端 DoH）
├─ desktop/                     桌面镜像 Dockerfile 与初始化 / 工具脚本
│  └─ keysync/                  GTK 输入法模块源码（防中文丢字，构建镜像时编译）
├─ docs/
│  ├─ index.html                项目主页（可用 GitHub Pages 发布：Settings → Pages → main 分支的 /docs）
│  ├─ assets/                   主页和 README 用的形象图（AI 生成，见下文）
│  ├─ architecture.md           技术架构、隔离做法与已知限制
│  └─ input-drop.md             中文输入丢字的原因、证据与修复
├─ tools/
│  └─ input-repro/              丢字复现与回归测试工具（在桌面容器里运行）
├─ mac/                         macOS 双击脚本（start / stop / update / check / config / rebuild）
└─ windows/                     Windows 双击脚本与 .wslconfig 示例
```

---

## 快速部署

### 1. 环境要求

- **macOS**（Apple Silicon / Intel）或 **Windows 10/11 64 位**（WSL 2）。主要在 macOS（Apple 芯片）上测试；Windows 脚本已在 Windows 11 + Docker Desktop 4.55（WSL 2）上实测。
- 建议宿主机内存 **16 GB+**，Docker Desktop 默认推荐分配 **10 核 CPU / 8 GB 内存**（容器 `MEM_LIMIT=6g` 留出 2 GB 余量防 OOM；按需动态占用），磁盘剩余 **15 GB+**
- 已安装 **Docker Desktop** 和本机代理软件（Clash / Mihomo / sing-box / Karing 等支持 SOCKS5 的客户端）
- 本机浏览器建议使用 **Chrome** 或 **Edge**

> **拉取镜像提示**：如果宿主机网络无法直连 `lscr.io` / `ghcr.io`，请在 **Docker Desktop → Settings → Resources → Proxies** 中填写本机代理地址后重启 Docker Desktop。

### 2. 配置代理（必做）

复制模板文件并填入你宿主机代理的端口。这个端口需要**同时支持 SOCKS5 和 HTTP**（即"混合端口"，Clash / Mihomo、Karing、v2rayN 等软件的默认端口就是）：运行时容器的全部流量经 SOCKS5 走代理，构建镜像时的下载经 HTTP 走代理。建议在代理软件中使用全局模式，避免国内域名被分流直连。如果你的软件把两种协议分在两个端口，下面第 1 步填 SOCKS5 端口，第 2 步填 HTTP 端口。原因和其他代理情况见 [docs/architecture.md](docs/architecture.md) 的"代理协议"一节。

```bash
cp .env.example .env
cp proxy/sing-box.json.example proxy/sing-box.json
```

1. 编辑 `proxy/sing-box.json`，将 `outbounds[0].server_port` 改为你的宿主机 SOCKS5 代理端口（例如 `7890`）：
   ```json
   "outbounds": [
     {
       "type": "socks",
       "tag": "upstream-proxy",
       "server": "host.docker.internal",
       "server_port": 7890,
       "version": "5"
     }
   ]
   ```
2. 编辑 `.env`，将 `PROXY_URL` 的端口同步改成同一个端口（构建镜像时用 HTTP 协议访问）；如需在容器内直接操作宿主机的 skill 库、桌面、下载或代码目录（并由 `hostrun` 自动换算到宿主机满血执行），按需配置以下映射（全部支持自定义目录）：
   ```env
   PROXY_URL=http://host.docker.internal:7890
   # 可选：自定义宿主机目录映射（容器内统一挂载在 /skills 与 /workspace/*）
   SKILLS_DIR=/Users/yourname/.agents/skills
   DESKTOP_DIR=/Users/yourname/Desktop
   DOWNLOADS_DIR=/Users/yourname/Downloads
   CODE_DIR=/Users/yourname/code
   ```

> **macOS 快捷方式**：首次直接双击 `mac/start.command` 时，如果未创建 `.env` 和 `proxy/sing-box.json`，脚本会自动从模板复制并询问代理：代理软件在这台电脑上时只填端口；代理在局域网另一台电脑上时填 `IP:端口`（那台电脑的代理要开启"允许局域网连接"）。填完会当场测试能不能连通，再询问共享目录。
> 若 macOS 15+ 提示无法打开下载的脚本，可在项目目录执行一次：`xattr -dr com.apple.quarantine .`
>
> **Windows 快捷方式**：首次双击 `windows\start.bat` 时，脚本同样会从模板生成配置、询问代理（填法同上）并当场测试，再询问数据目录，并按 Windows 的显示缩放设置 `BOX_SCALE`：200% 及以上用 2，其余用 1。启动完成后，用 Chrome（没有时用 Edge）的独立应用窗口打开桌面并最大化。代理软件请用全局模式：规则模式下国内网站会直连，暴露真实 IP，双击 `windows\check.bat` 可以看到两个出口是否一致。
>
> **桌面图标**：第一次启动成功后，脚本会在桌面放一个「GoldCage 金丝笼」图标（Mac 上是一个小程序，Windows 上是浏览器快捷方式）。双击它直接用 Chrome（Windows 上没有 Chrome 时用 Edge）的独立窗口打开 `http://127.0.0.1:3000`，不经过脚本。容器常驻后台，所以请把 Docker Desktop 设成开机自启（Settings → General → Start Docker Desktop when you sign in）。端口或项目位置变了，下次启动会自动更新图标；把图标删掉后，脚本不会再放回来；作者自用时不放图标。

### 3. 构建并启动

手动部署时，先在 `.env` 里给 `BOX_HOSTNAME` 填一个像真实电脑的名字（例如 `maya-desktop`，不要用别人也会用的固定值）。双击 `mac/start.command` 会自动生成。

```bash
docker volume create desktop_config   # 数据卷，名字与 .env 的 DATA_VOLUME 一致；仅首次需要
docker compose build
docker compose up -d
```

硬件身份和 machine-id 在容器首次启动时自动生成，不用手动设置。

> 手动部署不会自动启用 DMI 覆盖层。Docker Desktop for Mac 的虚拟机没有 DMI，不需要它；其他环境可以照 `mac/start.command` 里的检测逻辑，把 `compose.dmi.yaml` 复制为 `compose.override.yaml`。

启动完成后，用 Chrome / Edge 打开：

```text
http://127.0.0.1:3000
```

> 只能用 `127.0.0.1` 或 `localhost` 打开：网页客户端需要浏览器的安全上下文，换成其他地址的 HTTP 会提示需要 HTTPS。
>
> `compose.yaml` 固定了默认项目名 `goldcage`。同一台电脑上不要在另一个目录再启动一份，否则会替换掉正在运行的那套容器。需要多套并存时，用 `mac/new-instance.command` 或下文"一机多开"的方式。

---

## 日常操作入口

| 操作 | 桌面内操作 | Mac 脚本 | Windows 脚本 | 命令行 |
|---|---|---|---|---|
| 启动桌面（已经在运行就直接打开窗口；有多套时会让你选一套或全部） | — | 双击 `mac/start.command`，之后也可以双击桌面图标 | 双击 `windows\start.bat`，之后也可以双击桌面图标 | `docker compose up -d` |
| 停止桌面（同上） | — | 双击 `mac/stop.command` | 双击 `windows\stop.bat` | `docker compose stop` |
| **新建一套（多开）** | — | 双击 `mac/new-instance.command` | — | 见下文"一机多开" |
| **一键升级 Claude 全家桶** | 双击桌面 **`Update Claude`** | 双击 `mac/update.command` | 双击 `windows\update.bat` | `docker compose exec -u root desktop box-update` |
| 隐私与网络出口自检 | 终端运行 `box-check` | 双击 `mac/check.command` | 双击 `windows\check.bat` | `docker compose exec -u root desktop box-check` |
| 修改共享 / 数据目录 | — | 双击 `mac/config.command` | 双击 `windows\config.bat` | 编辑 `.env` |
| 更新镜像：更新了项目代码、改了 `desktop/` 后，或者想换上最新的底座（平时启动不会自动更新） | — | 双击 `mac/rebuild.command`（先自动备份数据卷到 `~/goldcage-backups/`，失败自动回滚；加 `--check` 只检查） | 双击 `windows\rebuild.bat` | `docker compose build --pull` 后 `docker compose up -d` |

Mac 脚本也可以在终端里带实例名运行，例如 `mac/start.command work`、`mac/rebuild.command --check work`。命令行方式操作某一套时，加上项目名和它的 env 文件：`docker compose -p goldcage-work --env-file instances/work/.env <命令>`。

---

## 一机多开（多个账号）

同一台电脑可以同时运行多套 GoldCage。每套互相独立：
- **数据卷**：登录状态、Chrome 资料、Claude Code 各存各的，可以各登录一个账号；
- **端口**：默认实例用 3000，新实例从 3100 起自动分配，浏览器里分别打开；
- **身份**：主机名、硬件身份、machine-id 各自随机生成；
- **上游代理**：每套有自己的 `sing-box.json`，可以指向宿主机上不同的 SOCKS5 端口。

**新建**：双击 `mac/new-instance.command`，输入名字（例如 `work`），再确认这套用哪个代理（本机端口或局域网的 `IP:端口`），它会生成 `instances/work/` 下的配置并启动。新实例沿用默认实例的共享目录、缩放和内存设置，需要不同的值时编辑 `instances/work/.env`。

**内存**：每套空闲时约占 1–2 GB，打开 Claude 和 Chrome 后会更多。每多开一套，建议在 Docker Desktop 里多分配 4–6 GB，并按需调低各套 `.env` 里的 `MEM_LIMIT`。

**删除一套**（会永久删除这套的登录状态等数据，先确认不再需要）：
```bash
docker compose -p goldcage-work --env-file instances/work/.env down
docker volume rm desktop-work_config
rm -r instances/work
```

Windows 脚本暂时只管理默认实例，多开请用上面的命令行方式。每个账号都需要遵守 Anthropic 的使用条款。

---

## 首次使用

1. 打开 `http://127.0.0.1:3000`，桌面已内置图标：**`Claude`**、**`Claude Code (Chrome)`**、**`Claude Duet`**、**`Google Chrome`**、**`Update Claude`**。
2. 打开 **Google Chrome**，托管策略会自动拉取安装官方 **Claude in Chrome** 插件，登录后即可使用。
3. 分别登录你的 **Claude Desktop**、**Claude Code** 和 **Claude Duet** 账号。
4. 运行一次自检（`box-check`），确认国内外出口 IP、DNS、时区与语言均符合预期。

---

## 可选进阶：对接宿主机满血性能（`hostrun`）

容器镜像已内置 `hostrun` 与一键对接工具 `box-hostrun-setup`（默认未激活，不影响纯隔离模式）。当需要让容器内的 Claude Code 把编译、视频硬件转码（`ffmpeg`）、本地工具等重活交给物理宿主机执行时，可按以下两步开启：

1. 在宿主机开启 SSH（macOS：**系统设置 → 通用 → 共享 → 远程登录**）。
2. 在容器终端运行：
   ```bash
   box-hostrun-setup --host-user <你的宿主机用户名>
   ```
   - 首次运行会在容器内生成独立 SSH 密钥并打印公钥；按提示将公钥追加到宿主机 `~/.ssh/authorized_keys` 后，再重跑一次 `box-hostrun-setup` 即可自动完成宿主机 `tmux` 环境快照、`/workspace/*` 与 `/skills` 路径映射、宿主机 skill 全量符号链接同步（`hostrun --sync`）、全局 `CLAUDE.md` 与 skill 写入和端到端自检。
   - **自定义目录映射**：如需挂载其他自定义目录，可在 `compose.yaml` 中添加挂载并在运行 `box-hostrun-setup` 时追加 `--map 容器路径=宿主机路径`（可多次指定）。
   - 如需读取宿主机钥匙串（如 `gh` / `lark-cli`），加 `--keychain on`。
   - 如只需限制宿主机可执行命令，可在宿主机 `authorized_keys` 对应公钥前加上 `restrict,command="<你的白名单脚本>"`。

---

## 安全与注意事项

- **持久化运行与关键数据防误删**：
  - `net` 与 `desktop` 均已配置 `restart: unless-stopped`，配合 Docker Desktop 开机自启，电脑重启后容器会自动拉起。
  - 数据卷（名字见 `.env` 的 `DATA_VOLUME`，含所有登录态、Chrome 资料、Claude Code、SSH 密钥、身份文件）已在 `compose.yaml` 设为 `external: true`，即使误执行 `docker compose down -v` **也不会删除该卷**。旧版本安装没有设置 `DATA_VOLUME` 时，沿用原来的 `claudebox-home`。
  - 如需备份数据卷到本机压缩包（把 `desktop_config` 换成你的卷名），或者直接用 `mac/rebuild.command`，它会先自动备份：
    ```bash
    docker run --rm -v desktop_config:/src:ro -v "$PWD":/bak alpine tar czf /bak/desktop_config-backup.tar.gz -C /src .
    ```
- **宿主机代理中断不会泄露 IP（Kill-Switch）**：`proxy/sing-box.json` 仅配置 `upstream-proxy` 出站且无 `direct` 回退；宿主机代理断开时容器会直接断网，待代理恢复后自动恢复连通。
- **切换网络时会短暂断网**：插拔网线、换 Wi‑Fi 时，部分代理软件（例如 Karing）会重启代理核心，容器会因此断网一两分钟，正在进行的 Claude 请求需要重发。网关已开启 DNS 乐观缓存，能让代理恢复后立即连通。修改 `proxy/sing-box.json` 后，用 `docker kill -s HUP goldcage-net-1` 热加载，不要重启 `net` 容器（会把桌面一起断网）。详见 [docs/architecture.md](docs/architecture.md)。
- **Skill 映射与创建规范**：
  - 宿主机 skill 库通过 `SKILLS_DIR` 读写挂载到容器 `/skills`，由 `hostrun --sync` 在 `~/.claude/skills/` 内自动建符号链接；**不要直接覆盖挂载 `/config/.claude/skills/`**（会覆盖内置 `claude-vm-hostrun` skill）。
  - 在容器内新建或安装 skill 时，一律放入 `/skills/<名字>/`（对应宿主机 `~/.agents/skills/<名字>/`）并执行 `hostrun --link-skill <名字>`，确保与物理机始终是同一份。
- **Claude Code「本地」模式入口**：
  - 需使用桌面左下角原生 **`Claude`** 图标（Claude Desktop）里的 Code 标签页，或 **`Claude Code (Chrome)`** 终端；在 Chrome 网页版打开 `claude.ai/code` 会提示「本地（仅限桌面应用）」。
- **Chrome 纯英文环境与开机免弹窗**：
  - 已通过托管策略锁死 `en-US`、`ForcedLanguages: ["en-US", "en"]` 并禁用 Google `preferences` 偏好同步（防止登录 Google 账号后同步回中文）；同时已启用 `--password-store=basic` 避免刚开机弹出 GNOME Keyring 解锁授权框。
- **中文输入防丢字（keysync 模块）**：
  - 原因：键盘布局里没有的字（所有汉字）由 Selkies 临时绑到一个空闲 X 键码上，约 26 ms 后再按下这个键码。Chrome / Claude 桌面版通过 GTK 输入法上下文把按键换成文字，查的是 GTK 自己缓存的键码表；这份缓存要等程序主线程空下来才刷新。主线程一忙（Claude 桌面版同时跑着几个 Claude Code 会话时很常见），按键就按旧表翻译：这个字会丢掉，或者变成该键码上一次绑过的字。所以丢字时有时无，越是 Claude 正在输出时越容易出现。
  - 修法：镜像里编译并启用了一个很小的 GTK 输入法模块 `keysync`（`desktop/keysync/im-keysync.c`，环境变量 `GTK_IM_MODULE=keysync`）。按键时它直接向 X 服务器查询这个键码**当前**绑定的字符再提交，不依赖过期的缓存；其他按键原样交给 GTK 默认处理。它不是中文输入法，也不起任何进程。
  - 还有一种丢字：主线程卡顿过一次之后，Chrome 可能把轮换中的某个键码一直认成 Meta 修饰键，绑在这个键码上的字每次都丢。Selkies 让一个字一直占着同一个键码，所以表现为"总是那几个字打不进去，'的'却没事"。keysync 把这类字推迟到键抬起之后再提交，避开 Chrome 丢字的那段时间。
  - 效果：测试台里，主线程反复卡顿和卡顿之后的空闲输入都是 0 丢字、0 错字。测试台用的是 Google Chrome，Claude 桌面版的实际效果要靠日常使用确认；仍遇到丢字时，重启 Claude 桌面版即可清掉被认错的键码。详见 [docs/input-drop.md](docs/input-drop.md)。
  - 桌面启动时仍会预占 `keycode 8 / 93 / 197 / 202`（`30-user-setup`）。实测预占与否对丢字没有明显影响，保留只是为了少改动。
  - 只对 GTK 3 程序生效（Chrome、Claude 桌面版、xfce4-terminal 等）。密码框不经过输入法模块。
  - 排查经过、测试数据和回归测试方法见 [docs/input-drop.md](docs/input-drop.md)。
- **内存分配说明**：
  - Docker Desktop 与容器 `MEM_LIMIT` 均为**按需动态分配**（启动时仅占几十 MB～1-2 GB，不会直接吃满）。建议 Docker Desktop 虚拟机内存设 **8 GB**、`.env` 里 `MEM_LIMIT=6g`（留 2 GB 余量防虚拟机 OOM）；彻底退出 Docker Desktop 后内存会 100% 归还宿主机。
- **macOS `Cmd+W` 快捷键说明**：
  - macOS 原生菜单栏会优先拦截普通浏览器的 `Cmd+W`。建议把 `http://127.0.0.1:3000` 装成独立 App：Chrome 菜单 →「投射、保存和分享」→「将页面作为应用安装…」，在弹出的对话框里可以把名字改成 **`GoldCage`**。应用默认名字取自 `.env` 的 `UI_TITLE`（默认 `Desktop`：这个值在容器里也读得到，所以默认不用项目名；不在乎的话可以直接设成 `UI_TITLE=GoldCage`）。然后在 **系统设置 → 键盘 → 键盘快捷键 → App 快捷键** 中，单独给这个 App 把 `关闭窗口`（英文 `Close Window`）改绑为其他组合键（如 `⌃⌥⌘W`）；或在窗口模式下直接使用 **`Ctrl+W`**。
- **多块显示器**：浏览器窗口在 Retina 屏和普通屏之间拖动时，桌面的分辨率和界面大小保持不变。网页客户端把像素密度固定为 `BOX_SCALE`，普通屏上的画面是按 2 倍分辨率渲染后缩小显示，更清晰。
- **时区与地区**：默认锁定 `America/Los_Angeles` / `en_US.UTF-8`；若使用其他地区代理节点，可按需调整 `compose.yaml`、`desktop/Dockerfile` 与 `desktop/root/custom-cont-init.d/05-locale-proxy`。
- **容器限制**：
  - Claude Desktop 的 **Cowork**（需 KVM 嵌套虚拟化）在 Docker 容器内不可用，建议直接用桌面里的 **Claude Code** 替代。
  - Docker Desktop for Mac 无物理 GPU 直通，重度编译或视频硬件转码可通过 `hostrun` 交给物理宿主机执行。
  - 仅绑定 `127.0.0.1:3000`；如需额外开启网页登录密码，可在 `compose.yaml` 的 `desktop.environment` 中添加 `CUSTOM_USER` 和 `PASSWORD`。

---

## Chrome 沙箱

桌面镜像里的 Chrome、Chromium 和 Claude Duet 使用浏览器沙箱。升级旧部署时，请重新构建桌面镜像并重建 `desktop` 服务，让 Compose 配置里的 seccomp 规则生效。打开 Chrome 后，访问 `chrome://sandbox`，检查 **Layer 1 Sandbox** 显示 **Namespace**，**Seccomp-BPF sandbox** 显示 **Yes**。

如果 Chrome 提示 `No usable sandbox` 或 `Operation not permitted`，请检查 Docker 是否允许普通用户创建用户命名空间，以及桌面服务是否已使用仓库自带的 seccomp 配置。

## T3 Code 原生桌面版

桌面镜像内置 T3 Code 0.1.17。构建时会从官方版本下载对应架构的 Debian 包，并核对 SHA-256。重建镜像后，打开 GoldCage 桌面，双击原有的 **T3 Code (GoldCage)** 快捷方式，或使用新部署时生成的 **T3 Code (Beta)** 图标。Windows 可以在现有部署目录执行 `cmd /c windows\rebuild.bat` 应用新镜像。保留原有 `/config` 挂载即可继续使用存放在其中的设置与项目。

GoldCage 的默认容器权限无法启动 T3 Code 的 Chromium 沙箱，所以桌面入口为 T3 Code 单独传入 `--no-sandbox`。这会降低渲染进程隔离性。请在可信项目中使用。

## 许可证

Copyright © 2026 [jidouqie](https://github.com/jidouqie)。作者 jidouqie，欢迎抖音关注「吉豆茄」。

镜像内的版权声明和许可证链接见 `/usr/local/share/doc/goldcage/copyright`。

本项目自己的代码、脚本、配置和文档，按 **[PolyForm Noncommercial License 1.0.0](LICENSE)** 授权（SPDX：`PolyForm-Noncommercial-1.0.0`）。这是"源码公开、禁止商用"的许可证，不属于 OSI 定义的开源许可证。

**允许（免费）：**
- 个人使用：个人学习、研究、实验、测试、爱好项目、私人娱乐，前提是没有预期的商业用途；
- 非营利机构使用：慈善组织、教育机构、公共研究机构、公共安全或卫生机构、环保组织、政府机构；
- 在上述用途范围内复制、修改、二次分发，但必须附上许可证全文（或其网址），并保留 LICENSE 开头以 `Required Notice:` 开头的版权声明行。

**不允许：**
- 任何商业用途。例如：公司或个人用它开展业务、拿它做付费服务或付费产品、把它或修改版出售或打包出售。公司内部用于业务也算商业用途。

需要商用授权，请先通过 GitHub 联系作者 [jidouqie](https://github.com/jidouqie)。以上只是通俗说明，一切以 [LICENSE](LICENSE) 原文为准。

### 形象素材

`docs/assets/` 里的图片是「Claude 大小姐 · 金丝笼」形象，由 jidouqie 用 AI 生成，形象基于 B 站画师 ZipZipPipe 的「Claude娘」二创。这些图片不包含在上面的代码许可证里。

### 第三方软件

本仓库只包含 GoldCage 自己的脚本、配置和文档，不包含任何第三方程序。构建镜像时，会从各自的官方来源下载并安装下列软件。它们各自遵循自己的许可证或服务条款，不受本项目许可证约束，也不因本项目而获得额外授权：
- LinuxServer.io 的 `webtop` 底座镜像，以及其中的 Selkies、XFCE、Debian 软件包；
- `ghcr.io/sagernet/sing-box`；
- Claude 桌面版、Claude Code（Anthropic）和 Claude in Chrome 插件；
- Google Chrome（arm64 上可能改装 Chromium）；
- GTK 等编译 keysync 模块时用到的系统库。

使用 Claude 和 Chrome 时，需要遵守 Anthropic 和 Google 各自的服务条款。
