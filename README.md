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
  <img alt="宿主机：macOS / Windows (Beta)" src="https://img.shields.io/badge/host-macOS%20%7C%20Windows%20(Beta)-5c1022">
  <img alt="架构：arm64 / amd64" src="https://img.shields.io/badge/arch-arm64%20%7C%20amd64-5c1022">
  <img alt="运行在 Docker Desktop" src="https://img.shields.io/badge/runs%20on-Docker%20Desktop-c9a24a">
</p>

<p align="center">
  <a href="#快速部署">快速开始</a> ·
  <a href="#宿主机互通大脑在笼子身体在真机hostrun">宿主机互通（Mac / Win 测试版）</a> ·
  <a href="docs/architecture.md">技术架构</a> ·
  <a href="#一机多开多个账号">一机多开</a> ·
  <a href="docs/architecture.md#10-安全模型与已知限制">已知限制</a> ·
  <a href="https://jidouqie.github.io/goldcage/">项目主页</a>
</p>

> [!IMPORTANT]
> **本方案免费、源码公开。** 作者 **jidouqie**，X / Bilibili / 抖音 / YouTube / 公众号 全网同名 **「吉豆茄」**，欢迎关注。

<table>
<tr>
<td width="33%" valign="top"><b>开箱即用</b><br>Claude 桌面版、Claude Code、Chrome 和 Claude in Chrome 插件全部预装，桌面上一键升级。</td>
<td width="33%" valign="top"><b>只走代理</b><br>sing-box TUN 接管全部流量和 DNS，没有直连出口；代理断开就断网，不会退回直连暴露真实 IP。</td>
<td width="33%" valign="top"><b>环境随 IP 构建锁定</b><br>首次构建按代理 IP 自动同步时区与英文地区并永久锁定；不支持地区自动告警，后续 IP 变动自动阻断确认。</td>
</tr>
<tr>
<td valign="top"><b>每台身份随机</b><br>主机名、硬件身份、machine-id 首次启动时随机生成，像真实的商用电脑，之后不再变化。</td>
<td valign="top"><b>一机多开</b><br>每套有独立的端口、数据卷和上游代理，可以各登录一个账号。</td>
<td valign="top"><b>开箱打通真机算力</b><br>安装启动默认打通 Mac / Windows（测试版）宿主机 SSH（<code>hostrun</code>）与目录共享，编译、独显转码、工具和 Skill 交回真机满血跑；也可一键切为纯隔离模式。</td>
</tr>
</table>

> [!NOTE]
> GoldCage 防的是 Claude 和它打开的网页通过常见途径读到你电脑的硬件、网络和地区特征，它不是防御恶意代码的沙箱。默认开启 `hostrun` 宿主机互通后，容器对宿主机有完整的命令执行权限（如需完全不碰真机，首次启动或运行 `config` 脚本时输入 `n` 即可切为纯隔离模式）；网页桌面默认不需要登录。部署前请先读 [已知限制](docs/architecture.md#10-安全模型与已知限制)。

## 为什么选择 GoldCage（对比传统虚拟机）

传统方案通常把 Claude 塞进 Parallels / VMware / UTM 等完整虚拟机里，但存在三个老大难问题：**磁盘与内存占用极大、无法发挥宿主机真实硬件性能、且容易因手动装中文环境/代理配置疏漏暴露环境特征**。GoldCage 从架构上解决了这三点：

| 维度 | 传统虚拟机方案 | GoldCage（Docker 隔离大脑 + 宿主机身体） |
|---|---|---|
| **空间与内存占用** | 动辄占用 30–60 GB 磁盘，且常驻切走大块内存 | 镜像仅 ~5.7 GB，CPU/内存按需动态占用，空闲极低，数据卷 `external: true` 防误删 |
| **算力与硬件性能** | 受限于虚拟化层，编译、渲染、本地工具严重缩水 | 通过内置 `hostrun` + 目录映射（`/workspace/*`、`/skills`），重活直接交给物理机 100% 满血跑 |
| **网络与 DNS 防泄漏** | 依赖手工设代理，易遗漏裸 TCP/UDP/DNS 或分流直连 | 独立 `sing-box` TUN 透明网关接管全流量与远端 DoH，无明文代理变量，**宿主机断代理自动硬断流（Kill-Switch）** |
| **环境纯净度** | 容易残留中文输入法、浏览器同步中文、时区与出口 IP 错位 | 按代理出口 IP 自动对齐时区与地区（`en_US` / `en_GB` / `en_SG` 等，界面始终纯英文）、无输入法进程、Chrome 策略锁英文并禁偏好同步、无真机 DMI/MAC/WiFi/蓝牙、每台独立随机的主机名、硬件身份和 `machine-id` |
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
  - **多地区初始自适应与永久锁定 + 出口 IP 安全守卫**：
    - **初始对齐并永久锁定**：首次构建/初始化时自动按代理出口 IP 所在国家与 IANA 时区同步系统时区（`TZ` / `/etc/timezone`）、glibc 英文地区（`en_US.UTF-8`、`en_SG.UTF-8`、`en_GB.UTF-8`、`en_AU.UTF-8` 等，奥地利等非英语国家也保持 `en_GB.UTF-8` 纯英文界面而非切换小语种）与 Chrome `Accept-Language` 策略；**一旦构建完成，容器内部环境永久锁定不再变动**（需要其他国家环境时请用 `new-instance` 新开一套独立实例）。
    - **不支持地区告警阻断**：若检测到代理出口落入 Claude 官方不支持地区（如中国大陆 `CN`、香港 `HK`、澳门 `MO`、俄罗斯 `RU` 等），立即高危告警并阻断启动。
    - **后续启动 IP 变动阻断**：每次启动或打开前自动比对当前代理出口 IP 与锁定记录 `BOX_LOCKED_IP`；若发现 IP 变动，立即先阻断启动（若容器已在后台运行则同步暂停桌面容器防后台流量外发），仅在用户明确确认接受 IP 变更风险后才放行打开。
  - 每台安装首次启动时随机生成主机名、硬件身份（厂商、型号、序列号、UUID）和 `machine-id`：取值像真实的商用电脑，存在数据卷里不再变化，不同安装之间互不相同
  - 桌面会话启动前清掉容器配置用的环境变量，桌面里的程序看到的是普通桌面的环境
  - 针对高分屏与跨平台流畅度优化：原生 2x HiDPI 物理像素（`BOX_SCALE=2`，覆盖 Mac Retina 与 Windows 2K/4K 125%–200%+ 缩放；普通 1080p 屏自动用 `1`）+ 浏览器原生光标 + 默认 `H.264 4:2:0` 走宿主机浏览器 GPU 硬件解码 `60fps` + 静止瞬间自动 `PAINTOVER`（`CRF 12`）极清文字重绘（高配机可在 `.env` 设 `BOX_FULLCOLOR=true` 开启全程 4:4:4）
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
├─ mac/                         macOS 双击脚本（start / stop / hostrun / update / check / config / rebuild）
└─ windows/                     Windows 双击脚本（测试版：start / stop / hostrun / update / check / config / rebuild）与 .wslconfig 示例
```

---

## 快速部署

### 0. 让你的本地 AI 一键全自动部署（推荐，免手动配置）

如果你本机已经装有支持执行终端命令的 AI 编程助手（如 **Claude Code、Codex、Cursor、Windsurf、Antigravity、OpenClaw** 等），**无需自己手动改配置或敲命令**，直接把下面这句话复制发给你的 AI 即可全自动完成部署与验收：

```text
请阅读 https://github.com/jidouqie/goldcage 的 README（重点阅读「给 AI Agent 的全自动部署指令」一节），在我的电脑上全自动完成 GoldCage 克隆、本机代理端口探测、配置生成、镜像构建、容器启动、宿主机 hostrun 免密 SSH 对接与 box-check 自检，完成后告诉我本地访问地址和自检结果。
```

<details>
<summary><b>🤖 给 AI Agent 的全自动部署指令（Agent Automated Deployment SOP — AI 阅读后请直接按此执行，减少打扰用户）</b></summary>

当你（AI Agent）收到用户部署 GoldCage 的请求时，请**不要**直接交互式调用会等待键盘输入的 `start.command` / `start.bat`，而是按以下非交互确定性步骤直接替用户完成全套部署：

1. **前置检查（Docker 与克隆仓库）**：
   - 检查 `docker info`（若未启动，macOS 执行 `open -a Docker`，Windows 启动 `Docker Desktop.exe`，轮询等待就绪）。
   - 若当前不在 `goldcage` 仓库目录内，将其克隆到用户常用代码目录（如 `~/code/goldcage` 或 `D:/code/goldcage`）：
     `git clone https://github.com/jidouqie/goldcage.git && cd goldcage`
2. **自动探测宿主机混合代理端口与出口地区**：
   - 依次探测本机常见代理软件端口（如 `7890`、`7897`、`10808`、`10809`、`7891`、`20170`、`3066` 等，或检查宿主机系统代理设置 `scutil --proxy` / Windows 注册表 `Internet Settings\ProxyServer`），用 `curl -fsSL -m 6 --socks5-hostname 127.0.0.1:<PORT> https://ipinfo.io/json` 验证连通性并读取返回的 `ip`、`country`、`timezone`。
   - **合规校验**：若 `country` 属于 Claude 官方不支持地区（`CN`、`HK`、`MO`、`RU`、`BY`、`IR`、`KP`、`CU`、`SY`、`VE`、`MM`、`AF` 等），**暂停部署并提醒用户**先在代理软件中切换到美国、新加坡、英国、日本、欧盟等受支持节点并开启全局模式；只有在找不到任何可用代理端口时才向用户询问代理端口。
3. **非交互生成 `proxy/sing-box.json` 与 `.env`**：
   - 由 `proxy/sing-box.json.example` 生成 `proxy/sing-box.json`，将 `outbounds[0].server_port` 替换为探测通过的 `<PORT>`。
   - 由 `.env.example` 生成 `.env`（`chmod 600 .env`），填入：
     - `PROXY_URL=http://host.docker.internal:<PORT>`
     - `BOX_HOSTNAME=<随机真实电脑名，如 maya-desktop / ethan-workstation，勿用固定默认值>`
     - `DATA_VOLUME=desktop_config`（并执行 `docker volume create desktop_config`）
     - `BOX_COUNTRY=<探测到的2字母国家代码>`、`BOX_TZ=<探测到的IANA时区>`、`BOX_LANG=<对应纯英文UTF-8 locale：US/CA/PH 用 en_US.UTF-8 或 en_CA.UTF-8；SG 用 en_SG.UTF-8；GB/AT/欧洲等用 en_GB.UTF-8；AU 用 en_AU.UTF-8>`、`BOX_LOCKED_IP=<探测到的出口IP>`
     - `BOX_SCALE=2`（Mac Retina 或 Windows 开启 125%+ 缩放 / 2K·4K 屏均设为 `2`；仅原生 100% 缩放的 1080p 屏设为 `1`）
     - 默认开启宿主机互通 `HOSTRUN_ENABLED=1`，并按宿主机真实路径填入 `SKILLS_DIR`（`~/.agents/skills`，先创建该目录）、`DESKTOP_DIR`、`DOWNLOADS_DIR`、`CODE_DIR`（Windows 路径统一用正斜杠如 `D:/code`）。
4. **构建并启动双容器**：
   - 检测 DMI：若 `docker run --rm --entrypoint test debian:trixie-slim -d /sys/devices/virtual/dmi/id`（或构建完用桌面镜像检测）为真，复制 `cp compose.dmi.yaml compose.override.yaml`。
   - 执行 `docker compose build`（约需数分钟）并执行 `docker compose up -d`，轮询 `http://127.0.0.1:3000` 直至返回 HTTP 200。
5. **自动打通宿主机免密 SSH（`hostrun`）**：
   - 执行 `docker compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --print-pubkey` 获取容器公钥：
     - **macOS**：检查本机 `127.0.0.1:22`（未开时提示用户打开「系统设置 → 通用 → 共享 → 远程登录」），将公钥幂等追加到 `~/.ssh/authorized_keys`（`chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys`），然后执行 `docker compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --host-user "$(id -un)" --vm-name default --keychain on --map "/skills=$SKILLS_DIR" --map "/workspace/code=$CODE_DIR" ...`。
     - **Windows**：若 22 端口未通或管理员公钥未授权，提示或协助运行一次 `windows\hostrun.bat` 完成 UAC 提权开启 `OpenSSH.Server` 与 `C:\ProgramData\ssh\administrators_authorized_keys` 严格 ACL 授权。
6. **自检与交付**：
   - 执行 `docker compose exec -T -u root desktop /usr/local/bin/box-check` 核验出口 IP、时区一致性、身份随机化与权限隔离；
   - 告诉用户：图形桌面可通过 Chrome / Edge 打开 `http://127.0.0.1:3000`，纯终端 CLI 也可直接运行 `mac/claude.command`（或 `windows\claude.bat`）。

</details>

### 1. 环境要求

- **macOS**（Apple Silicon / Intel）或 **Windows 10/11 64 位（WSL 2，测试版）**。主要在 macOS（Apple 芯片）上开发与长期测试；**Windows 支持（含 Windows `hostrun` 宿主机互通）目前为测试版（Beta）**，基础桌面脚本在 Windows 11 + Docker Desktop 4.55（WSL 2）上验证过，遇到兼容性问题欢迎提 Issue 反馈。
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
2. 编辑 `.env`，将 `PROXY_URL` 的端口同步改成同一个端口（构建镜像时用 HTTP 协议访问）；默认 `HOSTRUN_ENABLED=1` 开启宿主机互通，按宿主机系统填写共享目录（双击 `mac/start.command` 或 `windows\start.bat` 时会自动填入并自动打通免密 SSH，无需手写）：
   ```env
   PROXY_URL=http://host.docker.internal:7890
   HOSTRUN_ENABLED=1

   # macOS 路径示例（容器内统一挂载在 /skills 与 /workspace/*）
   SKILLS_DIR=/Users/yourname/.agents/skills
   DESKTOP_DIR=/Users/yourname/Desktop
   DOWNLOADS_DIR=/Users/yourname/Downloads
   CODE_DIR=/Users/yourname/code

   # Windows 路径示例（请用正斜杠 /）
   # SKILLS_DIR=C:/Users/yourname/.agents/skills
   # DESKTOP_DIR=C:/Users/yourname/Desktop
   # DOWNLOADS_DIR=C:/Users/yourname/Downloads
   # CODE_DIR=D:/code
   ```

> **macOS 快捷方式（推荐）**：首次直接双击 `mac/start.command` 时，脚本会自动生成 `.env` 和 `proxy/sing-box.json`、询问并实测代理端口、默认开启宿主机共享目录（`~/.agents/skills`、桌面、下载、`~/code`），并**自动将容器 SSH 公钥写入本机 `~/.ssh/authorized_keys`、一键打通 `hostrun`**（若系统尚未开启「远程登录」，会自动弹出系统设置共享面板并在你打开开关后 1 秒内自动接通）。
> 若 macOS 15+ 提示无法打开下载的脚本，可在项目目录执行一次：`xattr -dr com.apple.quarantine .`
>
> **Windows 快捷方式（测试版）**：首次双击 `windows\start.bat` 时，脚本同样自动生成配置、实测代理、按系统缩放设置 `BOX_SCALE`、默认配置宿主机共享目录（优先 `D:/code` 等非系统盘），并通过一次管理员授权**自动安装启动 Windows 自带 OpenSSH Server、放行本机 22 端口防火墙、自动配置 `administrators_authorized_keys` 严格 ACL 权限、一键打通 `hostrun`**。启动完成后自动用 Chrome（没有时用 Edge）的独立应用窗口打开桌面并最大化。代理软件请用全局模式：规则模式下国内网站会直连，暴露真实 IP，双击 `windows\check.bat` 可以看到两个出口是否一致。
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

| 操作 | 桌面内操作 | Mac 脚本 | Windows 脚本（测试版） | 命令行 |
|---|---|---|---|---|
| 启动桌面（已经在运行就直接打开窗口；有多套时会让你选一套或全部） | — | 双击 `mac/start.command`，之后也可以双击桌面图标 | 双击 `windows\start.bat`，之后也可以双击桌面图标 | `docker compose up -d` |
| **本机原生终端直连 Claude Code（免开远程桌面，支持传参与 `--shell`）** | — | 双击或在终端运行 `mac/claude.command` | 双击或在终端运行 `windows\claude.bat` | `docker compose exec -u abc desktop box-claude` |
| 停止桌面（同上） | — | 双击 `mac/stop.command` | 双击 `windows\stop.bat` | `docker compose stop` |
| **新建一套（多开）** | — | 双击 `mac/new-instance.command` | — | 见下文"一机多开" |
| **打通 / 刷新宿主机 SSH 互通（`hostrun`）** | 终端运行 `box-hostrun-setup` | 双击 `mac/hostrun.command` | 双击 `windows\hostrun.bat` | `docker compose exec -u abc desktop box-hostrun-setup` |
| **一键升级 Claude 全家桶** | 双击桌面 **`Update Claude`** | 双击 `mac/update.command` | 双击 `windows\update.bat` | `docker compose exec -u root desktop box-update` |
| 隐私与网络出口自检 | 终端运行 `box-check` | 双击 `mac/check.command` | 双击 `windows\check.bat` | `docker compose exec -u root desktop box-check` |
| 修改数据目录 / 共享目录 / 互通开关 | — | 双击 `mac/config.command` | 双击 `windows\config.bat` | 编辑 `.env` |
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

## 宿主机互通：大脑在笼子，身体在真机（`hostrun`）

GoldCage 内置并深度集成了 `claude-vm-hostrun`（跨机 SSH 算力、工具与 Skill 调度方案），**安装启动后默认即为打通状态**，支持 **macOS** 与 **Windows 10/11（测试版 / Beta）** 宿主机。

### 1. 设计思想：为什么把“大脑”和“身体”拆开？

| 角色 | 运行在哪里 | 负责什么 | 生命周期 |
|---|---|---|---|
| **大脑** | **Docker 容器（金丝笼）** | Claude 桌面版、Claude Code、Chrome、纯净美区英文环境、透明代理出口、随机设备身份；读代码、改代码、轻量操作 | 随时可重建、多开、换号，互不污染 |
| **身体** | **物理宿主机（Mac / Win）** | 代码仓库、全局命令行工具（`brew` / `winget` / `node` / `python` / `ffmpeg`）、共用 Skill 库（`~/.agents/skills`）、100% 原生 CPU 与独显算力 | 只有一份正本，长期保留，多实例共享 |

这样既保住了容器里的**账号环境纯净与网络防泄漏**，又彻底消除了传统虚拟机/容器算力缩水、无 GPU 直通、每开一套都要重装工具和 Skill 的痛点。多开多个实例（`mac/new-instance.command`）时，每个新“大脑”启动后会自动接上同一副“身体”。

---

### 2. 开箱自动打通机制（macOS 与 Windows 方案对比）

首次双击 `mac/start.command` 或 `windows\start.bat` 时，宿主机脚本会自动生成容器专用 Ed25519 密钥、写入宿主机授权并运行 `box-hostrun-setup` 完成端到端自检，**全程无需手动复制粘贴 SSH 公钥**。

| 环节 | macOS 宿主机方案 | Windows 10/11 宿主机方案（测试版） |
|---|---|---|
| **SSH 服务开启** | 检测本机 22 端口；未开启时自动弹出「系统设置 → 通用 → 共享」，打开**远程登录**开关后 1 秒内自动接通 | 通过一次 UAC 管理员授权，自动安装并设为开机自启 Windows 自带 **OpenSSH Server（`sshd`）**，自动放行本机防火墙 TCP 22 端口 |
| **免密公钥下发** | 启动脚本自动将容器公钥幂等写入宿主机 `~/.ssh/authorized_keys`（自动设置 `700`/`600` 权限） | 自动同时写入 `%USERPROFILE%\.ssh\authorized_keys` 与管理员强制路径 `C:\ProgramData\ssh\administrators_authorized_keys`，并用系统 SID（`*S-1-5-18` / `*S-1-5-32-544`，兼容中英文系统）锁死严格 ACL |
| **后台任务守护** | 宿主机独立 `tmux` 服务（`tmux -L vmjobs`），与用户自己的 tmux 会话完全隔离 | 宿主机原生 **PowerShell 守护引擎（`hostjob.ps1`）**，通过 WMI `Win32_Process` 创建脱离 `sshd` 会话的独立后台进程，**无需安装 WSL 发行版或 `tmux`** |
| **环境与 Shell** | 自动抓取宿主机交互登录 `zsh` 的 `PATH` 与环境变量快照写入 `~/.zshenv` | 自动合并 Windows 注册表系统级/用户级 `Path` 与常见工具目录（`winget` / `scoop` / `npm` / `cargo` / `Git`）；原生兼容 PowerShell 命令与 `&&` / `||` 串联语法（自动调度 `pwsh` / Git Bash / `cmd`） |
| **硬件与凭据** | 默认开启 `--keychain on`（通过桌面会话 LaunchAgent 运行任务，`gh`、`lark-cli` 等可直接读 macOS 钥匙串） | 自动识别物理 CPU 与独立显卡（NVIDIA / AMD / Intel），`ffmpeg` NVENC 硬件转码、本地推理可直接满血调用独显；`~/.ssh` 与 `%APPDATA%` 凭据直接可用 |
| **日常刷新 / 修复** | 双击 **`mac/hostrun.command`** | 双击 **`windows\hostrun.bat`** |

> **什么时候需要双击 `hostrun.command` / `hostrun.bat`？**
> 1. 首次启动时跳过了开启 SSH，之后想重新接通；
> 2. 在宿主机新装了命令行工具、修改了 `~/.zshrc` 或系统环境变量，需要刷新容器侧快照；
> 3. 手动编辑了 `.env` 里的共享目录，想重新同步路径映射与 Skill 清单。

---

### 3. 目录映射与路径自动换算

容器与宿主机通过目录挂载共享同一份文件（无需来回拷贝），`hostrun` 在下发命令时会自动把容器当前工作目录和转发命令参数换算成宿主机真实路径：

| 容器内路径 | `.env` 变量 | macOS 默认路径 | Windows 默认路径 | 用途 |
|---|---|---|---|---|
| `/skills` | `SKILLS_DIR` | `~/.agents/skills` | `C:/Users/<用户名>/.agents/skills` | 宿主机全局共用 Skill 库（通过 `hostrun --link-skill` / `--sync` 软链到容器 `~/.claude/skills/`） |
| `/workspace/code` | `CODE_DIR` | `~/code`（可自定义） | `D:/code`（无 D 盘时为 `C:/Users/<用户名>/code`） | 代码与项目主工作区；容器内改代码，宿主机原地编译运行 |
| `/workspace/Desktop` | `DESKTOP_DIR` | `~/Desktop` | 系统桌面目录（兼容 OneDrive 桌面重定向） | 桌面文件直通读写 |
| `/workspace/Downloads` | `DOWNLOADS_DIR` | `~/Downloads` | `C:/Users/<用户名>/Downloads` | 下载目录直通读写 |

- **自定义额外共享目录**：在 `compose.yaml` 的 `desktop.volumes` 中添加挂载后，在容器内运行 `box-hostrun-setup --map /容器路径=/宿主机路径`（Windows 为 `--map /容器路径=E:/目录`，可重复指定）。
- **容器私有目录提示**：容器自己的 `/config`、`/tmp` 等目录宿主机看不到；需要交给宿主机编译、转码或处理的文件，请一律放在 `/workspace/*` 下。
- **Windows 磁盘性能建议**：Windows 下容器通过 WSL 2 挂载宿主机盘符（9P 协议），日常改代码加上由 `hostrun` 在 Windows 原生跑 `npm install` / 编译没有任何性能损耗（因为编译跑在原生 NTFS 上，不经过容器文件层！）；切勿反过来在容器内部对 `/workspace/code` 跑海量小文件的 `npm install` 或重度编译。

---

### 4. `hostrun` 常用命令与工作流

`box-hostrun-setup` 已经把完整分工规则写进了容器的 `~/.claude/CLAUDE.md` 和 `claude-vm-hostrun` skill——**平时在 Claude Desktop 或 Claude Code 里直接用自然语言交代任务，Claude 会自动用 `hostrun` 在宿主机执行重活、安装工具和同步 Skill**。你也可以在容器终端手动调用：

```bash
# 1) 在共享目录项目中直接跑重活（自动换算当前路径，输出与退出码原样返回）
cd /workspace/code/my-app
hostrun npm run build
hostrun 'npm ci && npm test'

# 2) 耗时超过 1 分钟的重任务放后台（断线、命令超时任务也不会停！）
hostrun -d build npm run build
hostrun --wait build -T 300        # 分段等待最多 300 秒；超时返回 124，任务仍在宿主机继续跑
hostrun --ls                       # 查看宿主机运行中和最近结束的任务（区分不同多开实例）
hostrun --log build -f             # 持续查看日志
hostrun --attach fg-xxxx           # 前台命令意外中断后，重新接回完整输出与退出码
hostrun --kill build               # 结束宿主机任务（Windows 下自动连同子进程树一起终止）

# 3) 与当前目录无关的命令（加 -H 在宿主机主目录执行，例如给真机装工具）
hostrun -H 'brew install ffmpeg'           # macOS
hostrun -H 'winget install Gyan.FFmpeg'    # Windows

# 4) 给宿主机工具建容器内转发命令（shim）：建好后在容器里直接敲 ffmpeg 即可调用真机命令，路径参数自动换算
hostrun --shim ffmpeg
ffmpeg -i /workspace/Desktop/in.mp4 /workspace/Desktop/out.mp4
hostrun --shims                    # 查看已有转发命令（删除用 --unshim）

# 5) Skill 装在宿主机共用库，容器只建链接（多开实例一键同步）
hostrun -H 'npx -y skills add <包或仓库> -g -y'
hostrun --link-skill <skill名字>    # 链接到容器 ~/.claude/skills/ 并记入宿主机清单
hostrun --sync                     # 多开的新实例按宿主机清单一次接齐全部 Skill 与转发命令

# 6) 目录缓存与权限维护
hostrun --path /workspace/code/app # 测试容器路径 → 宿主机路径换算
hostrun --heal                     # 宿主机有文件但容器共享目录突然看不到时，一键刷新缓存
hostrun --fixperms /workspace/code # macOS/Linux 下修复容器新建文件的组写权限
```

---

### 5. 其他日常互通方式（剪贴板、临时传文件、本地端口互访）

- **双向剪贴板（文字 + 截图图片）**：
  - 使用 **Chrome** 或 **Edge** 打开桌面（首次点击桌面时在浏览器弹窗点**允许**剪贴板权限；若不慎点了拦截，页面右上角会提示点窗口右上角 `⋮ → 应用信息 → 剪贴板 → 允许` 一键恢复）。
  - 支持宿主机与容器桌面双向无缝复制粘贴**文字与图片/截图**；macOS 的 `Cmd+C` / `Cmd+V` 已自动映射为容器内 `Ctrl+C` / `Ctrl+V`。
  - **终端（含 `Claude Code (Chrome)`）贴心优化**：容器终端已直接支持按 **`Cmd+V`（Mac）/ `Ctrl+V`（Windows）** 粘贴（无需记忆 Linux 的 `Ctrl+Shift+V`），多行粘贴不再弹确认框，且用鼠标在终端框选文字即自动复制到本机剪贴板（避免误按 `Ctrl+C` 中断任务）。
- **临时拖拽上传 / 下载文件**：不想挂载整个目录时，可直接把宿主机文件拖进浏览器桌面窗口上传，或点击浏览器左侧隐藏的 Selkies 侧边栏上传 / 下载单个文件。
- **本地网络端口双向互访**：
  - **容器访问宿主机本地服务**（如宿主机跑的本地 API、数据库、Ollama 等）：宿主机服务监听 `0.0.0.0`，容器内直接访问 `http://host.docker.internal:<端口>`（`sing-box` 网关已对宿主机通信网段做直连放行，不经过外部代理）。
  - **宿主机浏览器访问容器内开发端口**：推荐直接用 `hostrun -d dev npm run dev` 把开发服务器跑在宿主机上，宿主机浏览器直接访问 `localhost:<端口>`；若服务必须跑在容器内部，因 `desktop` 共用 `net` 容器的网络命名空间（`network_mode: "service:net"`），端口映射**必须加在 `compose.yaml` 的 `net` 服务 `ports:` 下**（例如 `- "127.0.0.1:5173:5173"`），不要加在 `desktop` 服务下。

---

### 6. 隔离边界与切换「纯隔离模式」

- **默认互通模式的边界**：开启 `hostrun` 后，容器里的进程（包括 Claude）能以你当前宿主机用户的身份在真机执行命令，且全局 `CLAUDE.md` 中会写入宿主机硬件规格以指导算力调度。
- **一键切换纯隔离模式**：如果你需要完全不碰真机（不挂载任何真机目录、不连接真机 SSH）：
  - 首次启动询问是否开启宿主机互通时输入 `n`；或随时双击 `mac/config.command` / `windows\config.bat` 选择 `n`（等价于 `.env` 中 `HOSTRUN_ENABLED=0` 并清空 `*_DIR`），重启后所有挂载位均自动替换为容器内部的空占位卷（`scratch-*`）。
- **仅放行指定命令（白名单收紧）**：如果既想用真机硬件转码、又不想开放完整 Shell，可在宿主机 `authorized_keys`（Windows 管理员为 `C:\ProgramData\ssh\administrators_authorized_keys`）对应容器公钥前加上 `restrict,command="<你的白名单脚本>"`。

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
- **Claude Code「本地」模式与本机原生终端直连（免开远程桌面）**：
  - **桌面内使用**：使用桌面左下角原生 **`Claude`** 图标（Claude Desktop）里的 Code 标签页，或 **`Claude Code (Chrome)`** 终端；在 Chrome 网页版打开 `claude.ai/code` 会提示「本地（仅限桌面应用）」。
  - **本机原生终端直连（纯 CLI 用户推荐）**：如果平时主要用 Claude Code CLI、不想打开网页远程桌面，可直接双击或在任意本机终端（iTerm2、Ghostty、Cursor / VS Code 终端、Windows Terminal）运行 **`mac/claude.command`** 或 **`windows\claude.bat`**：
    - 容器未启动时会自动后台拉起（不弹浏览器远程桌面；浏览器未连接时 Selkies 不会执行 x264 视频编码，零画面开销）；
    - 自动按 `startwm.sh` 同款规则清洗 `SELKIES_*`、`LSIO_*` 等容器特征变量，直接运行容器内 **100% 官方原版交互式 `claude` CLI**（流量仍 100% 走 `sing-box` 透明代理，时区、语言、随机身份与 `hostrun` 全部照常生效，**无第三方 SDK 包装带来的订阅号风控风险**）；
    - 在宿主机共享目录（如 `~/code/my-app` 或 `D:\code\my-app`）下调用时，自动换算并定位到容器对应的 `/workspace/code/my-app`；支持透传参数（如 `mac/claude.command -c`、`mac/claude.command work -r`）或加 `--shell` 进入干净的容器交互式 `bash`。
  - **自定义无头服务 / 端口扩展（`compose.custom.yaml`）**：高阶用户若需在容器内自行运行纯终端编排工具（如 T3 Code、code-server 等）并向本机暴露端口，可将 `compose.custom.yaml.example` 复制为 `compose.custom.yaml`（多开实例可放到 `instances/<实例名>/compose.custom.yaml`），在 `net.ports` 下添加 `127.0.0.1:<端口>:<端口>`，启动脚本会自动叠加且不会与 DMI 覆盖层冲突。注意两点：① 自定义进程启动 Claude Code 时请调用 `/usr/local/bin/box-claude` 以清洗容器环境变量；② **使用 Claude Pro / Max 订阅（OAuth 登录）时，请勿使用基于 `Claude Agent SDK` 包装的第三方 Harness 驱动订阅凭证**（易触发官方合规风控），建议坚持使用官方 CLI 直连或纯伪终端（PTY）工具，且仅走 `127.0.0.1` 本机回环。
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
- **画面清晰度与流畅度调节（含 Windows 10/11 分数缩放发糊排查）**：
  - Windows 10（如 22H2）/ 11 笔记本与显示器常开启 **125% / 150% / 175%** 分数缩放。新版脚本已通过 `gdi32` 真实物理像素检测为所有 125%+ 缩放及 2K/4K 屏幕默认启用 `BOX_SCALE=2`（2x HiDPI 渲染 + 浏览器平滑超采样，彻底规避旧版误判为 `1x` 后放大拉伸发糊，以及最近邻采样导致的笔画锯齿）；若你使用的是早期生成的 `.env` 且里面仍是 `BOX_SCALE=1`，改成 `BOX_SCALE=2` 后重启容器（`docker compose up -d`）并强刷浏览器（`Ctrl+F5`）即可立刻变清晰。反之老旧低配电脑在 4K 屏上若觉得吃力，可改为 `BOX_SCALE=1`，并确保 Docker Desktop 分配了 **6 核+ CPU / 8 GB+ 内存**。
  - 默认 `BOX_FULLCOLOR=false` + `CRF 18` 让动态画面走宿主机浏览器 GPU 硬解（静止瞬间自动补发 `CRF 10` 极清静止帧）；高配机器若偏好滚动过程全程 4:4:4 色度，可在 `.env` 设 `BOX_FULLCOLOR=true` 或在左侧边栏视频设置中实时开启。若曾手动改过网页侧边栏分辨率导致异常，可在侧边栏「屏幕设置」点击「重置为窗口大小」。
- **多块显示器**：浏览器窗口在 Retina 屏和普通屏之间拖动时，桌面的分辨率和界面大小保持不变。网页客户端把像素密度固定为 `BOX_SCALE`，普通屏上的画面是按 2 倍分辨率渲染后缩小显示，更清晰。
- **时区、地区永久锁定与出口 IP 变动拦截**：
  - 首次构建/启动（或 `mac/new-instance.command` 新建多开实例）时，自动经代理探测出口 IP 的实际位置并同步全套时区与地区（如美国 → `America/Los_Angeles` + `en_US.UTF-8`；新加坡 → `Asia/Singapore` + `en_SG.UTF-8`；英国 → `Europe/London` + `en_GB.UTF-8`；奥地利等欧洲国家 → `Europe/Vienna` + `en_GB.UTF-8`），**界面与 Chrome 策略始终保持纯英文**。
  - **构建后环境锁定不动**：实例初始化完成后，地区与时区永久写入 `.env` 与数据卷 `/config/.region` 锁定，后续绝不自动跳变（如需使用另一国家节点，请新建独立多开实例）。
  - **不支持地区告警 & IP 变化先阻断**：检测到香港（`HK`）、中国大陆（`CN`）、俄罗斯（`RU`）等 Claude 不支持地区时立即告警拦截；后续每次启动若检测到代理出口 IP 与锁定的 `BOX_LOCKED_IP` 不同，会先阻断启动并暂停后台桌面容器，只有你明确输入确认接受 IP 变动风险后才会打开。
- **容器限制**：
  - Claude Desktop 的 **Cowork**（需 KVM 嵌套虚拟化）在 Docker 容器内不可用，建议直接用桌面里的 **Claude Code** 替代。
  - Docker Desktop for Mac 无物理 GPU 直通，重度编译或视频硬件转码可通过 `hostrun` 交给物理宿主机执行。
  - 仅绑定 `127.0.0.1:3000`；如需额外开启网页登录密码，可在 `compose.yaml` 的 `desktop.environment` 中添加 `CUSTOM_USER` 和 `PASSWORD`。

---

## 许可证

Copyright © 2026 [jidouqie](https://github.com/jidouqie)。作者 jidouqie，X / Bilibili / 抖音 / YouTube / 公众号 全网同名「吉豆茄」，欢迎关注。

镜像里多处写有署名声明（桌面壁纸、桌面说明文件、终端提示、网页客户端顶部、脚本输出）。二次分发时请保留署名。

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
