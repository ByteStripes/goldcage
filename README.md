<p align="center">
  <img src="docs/assets/banner.jpg" alt="GoldCage 的形象：关在金色鸟笼里的橙发少女「Claude 大小姐 · 金丝笼」" width="100%">
</p>

<h1 align="center">GoldCage · 金丝笼</h1>

<p align="center">
  <b>给 Claude 一只金丝笼。</b>在 Docker 里运行的隔离 Linux 桌面，预装 Claude 桌面版、Claude Code、T3 Code 和 Chrome。<br>
  全部流量经宿主机代理，代理一断就断网；每台安装身份随机；一台电脑可以多开。
</p>

<p align="center">
  <a href="LICENSE"><img alt="许可：PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-b03a2e"></a>
  <a href="LICENSE-NO-AI-TRAINING"><img alt="禁止 AI 训练语料：No AI Training" src="https://img.shields.io/badge/AI%20Training-Prohibited-8b0000"></a>
  <img alt="宿主机：macOS / Windows (Beta)" src="https://img.shields.io/badge/host-macOS%20%7C%20Windows%20(Beta)-5c1022">
  <img alt="架构：arm64 / amd64" src="https://img.shields.io/badge/arch-arm64%20%7C%20amd64-5c1022">
  <a href="#-支持-ai-一键全自动部署免手动配置"><img alt="支持 AI 一键自动部署" src="https://img.shields.io/badge/AI%20Agent-一键自动部署-1f7a4c"></a>
</p>

<p align="center">
  <a href="#-支持-ai-一键全自动部署免手动配置"><b>🤖 AI 一键自动部署</b></a> ·
  <a href="#快速部署">手动快速开始</a> ·
  <a href="#windows-个人与访客桌面">个人与访客桌面</a> ·
  <a href="#windows-启动时检查更新">Windows 一键升级</a> ·
  <a href="#宿主机互通大脑在笼子身体在真机hostrun">宿主机互通（Mac / Win 测试版）</a> ·
  <a href="docs/architecture.md">技术架构</a> ·
  <a href="#一机多开多个账号">一机多开</a> ·
  <a href="docs/architecture.md#10-安全模型与已知限制">已知限制</a> ·
  <a href="https://github.com/ByteStripes/goldcage">项目仓库</a>
</p>


## 🤖 支持 AI 一键全自动部署（免手动配置）

**本项目原生内置了给 AI Agent 使用的非交互全自动部署模式（`--auto` / `-Auto`）。** 如果你电脑上已有任何能操作终端的 AI 助手（**Claude Code、Codex、Cursor、Windsurf、Antigravity、OpenClaw** 等），**无需自己手动改配置或敲命令**——直接把下面这句话复制发给你的 AI，它就能自动帮你装好并验收整套环境：

```text
请阅读 https://github.com/ByteStripes/goldcage 的 README（按「给 AI Agent 的全自动部署指令」执行），在我的电脑上全自动完成 GoldCage 克隆、代理探测、镜像构建、容器启动、宿主机 hostrun 免密 SSH 对接与 box-check 自检，完成后告诉我本地访问地址和自检结果。
```

<details>
<summary><b>📖 给 AI Agent 阅读的全自动部署指令（Agent Automated Deployment SOP — AI 读到此段请直接按此执行）</b></summary>

当你（AI Agent）收到用户部署 GoldCage 的请求时，**请使用项目内置的非交互 `--auto` / `-Auto` 模式**（严禁直接无参运行交互式的 `start.command` 或 `start.bat`，否则会在终端等待键盘输入挂起）：

1. **前置检查与克隆仓库**：
   - 确认本机已安装 **Docker Desktop**（未安装则提示用户先安装 Docker Desktop；已安装但未启动时，`--auto` 脚本会自动拉起 Docker Desktop）。
   - 若当前不在仓库目录内，克隆到用户代码目录（macOS 推荐 `~/code/goldcage`，Windows 推荐 `D:/code/goldcage` 或 `~/code/goldcage`）：
     `git clone https://github.com/ByteStripes/goldcage.git && cd goldcage`
2. **执行一键非交互全自动部署（支持本机代理端口 & 独立 VPN 节点/订阅直连两种模式）**：
   - 若用户提供了**自建 VPN 节点链接或订阅链接**（`vless://`、`hy2://`、`trojan://`、`vmess://`、`ss://`、`https://...`），优先用 `--node` / `-Node`（容器独立直连，不依赖本机任何 VPN）；否则默认自动扫描本机代理端口：
   - **macOS**：
     ```bash
     # 方式 1（默认）：自动探测本机代理端口（或指定 --proxy 7890）
     ./mac/start.command --auto
     # 方式 2（零本机 VPN 依赖 / 多开独立 IP）：直接导入独立 VPN 节点或订阅链接
     ./mac/start.command --auto --node "<vless://或hy2://或https://订阅链接>"
     ```
     *（注：构建桌面镜像首次约需 5–20 分钟，请调高命令超时时间等待其完成；若未扫到本机代理端口，可向用户询问「提供自建 VPN 节点/订阅链接，或本机代理端口号」后用 `--node` 或 `--proxy` 重跑；纯隔离模式加 `--pure-isolation`。）*
   - **Windows 10/11（PowerShell）**：
     ```powershell
     # 方式 1（默认）：自动探测本机代理端口（或指定 -Proxy 7890）
     powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\goldcage.ps1 -Action start -Auto
     # 方式 2（零本机 VPN 依赖 / 多开独立 IP）：直接导入独立 VPN 节点或订阅链接
     powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\goldcage.ps1 -Action start -Auto -Node "<vless://或hy2://或https://订阅链接>"
     ```
     *（注：首次开启 Windows 自带 `OpenSSH.Server` 时系统会弹出一次 UAC 管理员确认框，提醒用户点「是」即可自动接通 `hostrun`。）*
   - **异常阻断处理**：若脚本输出 `🚨 严重警告：检测到当前代理出口 IP 属于 Claude 官方不受支持的地区`（如 `CN`、`HK`、`MO`、`RU` 等）并退出，**严禁绕过检查**，请立即告知用户更换受支持地区节点（美国、新加坡、英国、日本、欧盟等）或开启本机代理全局模式后再重跑。
3. **运行自检并向用户交付结果**：
   - 部署成功后执行一次完整自检：
     `docker compose exec -T -u root desktop /usr/local/bin/box-check`
   - 若 macOS 宿主机因未开启「系统设置 → 通用 → 共享 → 远程登录」暂未接通 `hostrun`，提醒用户开启该开关后双击 `mac/hostrun.command` 即可一键接通。
   - 向用户汇报：① 网页桌面地址 `http://127.0.0.1:3000`（建议用 Chrome 或 Edge 打开）；② 本机原生终端直连 CLI 入口 `mac/claude.command`（或 `windows\claude.bat`）；③ 锁定的出口 IP、国家与时区自检结果。

</details>

<table>
<tr>
<td width="33%" valign="top"><b>开箱即用</b><br>Claude 桌面版、Claude Code、T3 Code、Chrome 和 Claude in Chrome 插件全部预装，桌面上一键升级。</td>
<td width="33%" valign="top"><b>双模式全局出口 & 内核硬断流</b><br>支持本机代理端口（默认）或直接导入自建 VPN 节点/订阅链接（零本机 VPN 依赖）；<code>sing-box</code> TUN + <code>nftables</code> 内核防火墙双保险，网关崩溃也绝不直连漏真实 IP。</td>
<td width="33%" valign="top"><b>城市级时区随 IP 锁定</b><br>首次构建通过多源 GeoIP 识别出口 IP 所在具体城市并匹配该城市时区（不按国家一刀切），界面锁定纯英文；不支持地区自动告警，后续 IP 变动自动阻断确认。</td>
</tr>
<tr>
<td valign="top"><b>每台身份随机</b><br>主机名、硬件身份、machine-id 首次启动时随机生成，像真实的商用电脑，之后不再变化。</td>
<td valign="top"><b>一机多开 · 独立 IP 隔离</b><br>每套拥有独立端口、数据卷与独立身份，可分别导入不同的 VPN 节点链接实现多环境出口 IP 100% 物理隔离。</td>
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
| **网络与 DNS 防泄漏** | 依赖手工设代理，易遗漏裸 TCP/UDP/DNS 或分流直连 | 支持容器直连独立 VPN 节点/订阅（零本机 VPN 依赖）或走本机端口；`sing-box` TUN 100% 全局接管 + **`nftables` 内核级硬件断流防火墙（即使网关崩溃也 0 直连泄漏）** |
| **环境纯净度** | 容易残留中文输入法、浏览器同步中文、时区与出口 IP 错位 | 多源 GeoIP 定位出口 IP 所在**具体城市**并精确对齐该城市的时区与英文地区（如美西 `America/Los_Angeles` / 美中 `America/Chicago` / 美东 `America/New_York` / 新加坡 `Asia/Singapore` / 维也纳 `Europe/Vienna`，界面始终纯英文）、无输入法进程、Chrome 策略锁英文并禁偏好同步、无真机 DMI/MAC/WiFi/蓝牙、每台独立随机的主机名、硬件身份和 `machine-id` |
| **开箱即用与维护** | 手工装桌面版、CLI、插件，升级繁琐 | 预装 T3 Code、Claude Desktop、Claude Code、Claude Duet 和 Chrome 官方插件，可用 `Update Claude` 更新应用 |

## 特性一览

- **开箱即用的 Claude 全家桶**
  - **Claude Desktop**：官方 Linux 桌面端（支持 `arm64` / `amd64`）
  - **Claude Code CLI**：原生命令行版，预置 `Claude Code (Chrome)` 桌面快捷方式
  - **Claude Duet**：桌面独立 Web App 入口（`https://claude.ai/duet`）
  - **Google Chrome + 官方 Claude 插件**：通过 Chrome 托管策略（`ExtensionInstallForcelist`）自动预装官方 **Claude in Chrome** 插件（`fcoeoabgfenejglbffodgkkbkcdhcgfn`）并随 Chrome 自动保持最新
  - **一键升级（`Update Claude`）**：桌面图标 / 应用菜单 / 终端 `box-update` 检查 T3 Code、Claude Desktop、Claude Code CLI 和 Chrome，刷新插件托管策略
- **双模式全局透明出口 + 内核级硬件断流保护（Hardware Kill-Switch）**
  - **部署即选，随时可改**：默认支持走本机/局域网代理软件端口（`7890` 等），同时提供**直接导入独立 VPN 节点链接或订阅链接**选项（原生支持 `vless://` Reality/WS/gRPC、`hy2://` / `hysteria2://`、`trojan://`、`vmess://`、`ss://`、`tuic://`、`socks5://` 及 Base64 / Clash YAML / sing-box JSON 订阅），由容器内置 `sing-box` 100% 全局直连节点，**对本机 VPN 零依赖、零改动**；后期随时可双击 `config` 或编辑 `.env` 换节点、也可随时切回端口模式
  - **内核级防崩防漏（双重保险）**：除 `sing-box` 无 `direct` 直连出站外，网关容器启动时即挂载 **`nftables` 内核防火墙**（仅放行带 `0x29a` 加密隧道标记的出站包）并自动执行裸网直连拦截自检——**哪怕远端节点挂掉、甚至 `sing-box` 进程自身崩溃重启导致 `tun0` 消失，内核也会直接阻断 `eth0` 公网发包，数学意义上 0 直连泄漏风险**
  - 强制锁死 `/etc/resolv.conf` 走 `tun0` 远端加密 DoH，防止裸 DNS 泄漏；`desktop` 容器无 `NET_ADMIN` / `SYS_ADMIN` / `SYS_TIME` 权限，容器内 `sudo` 成 root 也拆不掉防火墙、改不了路由和系统时钟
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
├─ Start-GoldCage.cmd          Windows 选择个人、访客或同时启动
├─ Upgrade-Existing.cmd        旧版 Windows 启动器的一次性升级入口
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
└─ windows/                     Windows 双击脚本（测试版：start / stop / guest / stop-guest / hostrun / update / check / config / rebuild）与 .wslconfig 示例
```

---

## 快速部署

### Windows 新设备双击启动

1. [下载本仓库 ZIP](https://github.com/ByteStripes/goldcage/archive/refs/heads/main.zip)，**完整解压**到准备长期使用的本地目录，例如 `D:\docker\goldcage`。首次启动和检查更新可使用系统自带的 Windows PowerShell 5.1，无需 Git。请将项目放在容器共享的桌面、下载和代码目录之外。
2. 确认 Docker Desktop 使用 WSL 2 和 Linux 容器。首次使用请完成 Docker Desktop 的设置。若尚未安装，在提供 `winget` 的电脑上，启动器可在你确认后调用它安装 Docker Desktop。
3. 双击项目根目录的 **`Start-GoldCage.cmd`**。仅使用访客桌面可选 **2**，接着看[访客设置](#windows-个人与访客桌面)。使用个人桌面请先启动 Clash Verge 等代理客户端，再选 **1** 或回车。首次会用 HTTP 和 SOCKS5 测试本机 `7890`，若测试失败可以输入其他混合端口。无需填写订阅或密码。
4. **确认个人桌面的宿主机互通权限**。回车默认开启 hostrun，会共享工作目录，并可能请求管理员授权来启用 Windows OpenSSH 和防火墙规则。容器可用你的 Windows 账户执行命令。输入 `n` 可关闭此次安装的互通和目录共享。
5. 首次构建会下载数 GB 并显示进度，自动安装 Claude、浏览器和 T3 Code 最新稳定版。看到桌面窗口即完成，可跳过下方手动部署步骤。新设备默认使用本机 Docker 数据卷 `desktop_config`，需要重新登录，不会从旧电脑同步文件或账号。

**个人桌面日常使用**  双击 Windows 桌面的 GoldCage 图标或原目录的 `Start-GoldCage.cmd`，选 **1** 或回车。已停止的网关和桌面会按顺序启动，正在运行的桌面会直接打开。首次默认使用 [本机 3000 端口](http://127.0.0.1:3000/)，若被占用则在 3001 至 3010 中选择空闲端口，实际地址以窗口为准。

**旧版提示「原目录为」却没有路径时**  启动器现在一次读取 Docker 的容器列表，识别已停止的正式服务，并排除旧版备份等临时容器。如果确认两个原容器都已停止，可以在 Docker Desktop 中先启动 `goldcage-net-1`，再启动 `goldcage-desktop-1`。两者均运行后，从单独解压的新包运行 `Upgrade-Existing.cmd`，再回到原目录启动。若提示两个不同的实际目录，请检查快捷方式指向，避免覆盖旧项目。

**遇到错误**  保留整个目录，按提示修复后再双击。构建可以复用已完成的镜像层。已有安装请从原目录启动，避免多份目录指向同一个 Docker 项目。若需要更改数据目录或互通设置，请运行 `windows\config.bat`。更改目录前先备份数据，脚本不会迁移旧文件。

### Windows 个人与访客桌面

双击根目录的 **`Start-GoldCage.cmd`** 或原有的 Windows 桌面快捷方式，输入数字后按回车。两套桌面可以同时使用，选其中一套不会停止另一套。

| 选择 | 操作 | 本机入口 |
|---|---|---|
| `1` 或直接回车 | 启动或打开个人桌面，沿用原登录、文件、共享目录和代理 | 默认 [127.0.0.1:3000](http://127.0.0.1:3000/)，以启动器显示为准 |
| `2` | 启动或打开访客桌面，个人桌面可以保持停止 | [127.0.0.1:13001](http://127.0.0.1:13001/) |
| `3` | 先打开个人桌面，再打开访客桌面。访客启动失败时，个人桌面仍可用 | 两个独立窗口 |
| `4` | 只停止访客桌面及其网络容器，保留访客文件和登录状态 | — |
| `5` | 打开可视化多环境控制面板，管理个人实例、节点、订阅和出口检测 | 仅限本机 |
| `Q` | 退出菜单，保持两套桌面的运行状态 | — |

也可以直接双击 `windows\guest.bat` 和 `windows\stop-guest.bat` 启停访客。`windows\stop.bat` 只停止个人桌面。关闭浏览器窗口不会停机。需要自动化时，在项目根目录运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\goldcage.ps1 -Action start -Desktop both`。可将 `both` 换成 `personal`、`guest` 或 `stopGuest`。

**第一次启动访客**

1. 已有个人桌面时直接复用它的基础镜像，即使个人容器已停止也可以。启动器不会把正在使用的个人桌面打包。新设备可直接选 `2` 单独构建，按需指定仅用于下载桌面依赖的混合代理。访客网络容器首次构建还需要从 Docker Hub 和 Alpine 软件源下载文件。
2. 只在本机使用时，看到「访客 HTTPS 来源」直接回车。已有 HTTPS 反向代理时，输入浏览器地址栏中带 `https://` 的公网 IPv4 或域名，非标准端口要保留。例如 `https://guest.example.com:8443`。请勿填写路径、用户名、密码或订阅地址。
3. 等到出现「访客桌面就绪」。以后会复用访客容器及来源设置。旧版独立访客包的标准 `windows-v1` 容器和卷可继续使用。已有数据卷时会恢复访客自己的文件。访客容器在 Docker 重启后需通过启动器重新开启，防火墙检查通过后才会启动桌面。

**通过 FRP 访问**

只将 Windows 端的访客隧道指向 `127.0.0.1:13001`。关闭原来指向个人桌面的公网映射。服务端的隧道端口应仅供本机反向代理访问，公开入口使用有效 HTTPS 证书、独立身份验证和 WebSocket 转发。仅有公网 IP 时证书必须覆盖该 IP。不要直接对公网开放 `3000` 或 `13001`。来源设置用于限制浏览器连接，不能代替登录验证。启动器不会配置 FRP、证书或公网防火墙。

**数据与访问边界**

- 访客使用独立 Docker 项目 `goldcage-guest`，只把专用卷 `goldcage_guest_profile` 挂在 `/config`。不挂 Windows 桌面、下载、代码、技能库、Docker 套接字或个人卷。访客不会配置 hostrun、授权 SSH 或修改个人 `.env` 和代理文件。新建实例默认关闭浏览器剪贴板同步，旧实例请在浏览器拒绝剪贴板权限。
- 访客网络容器通过 nftables 限制出站，允许容器本地通信、已建立连接的回包和到外部 IPv4 的 TCP 80、443，拦截常见内网、宿主机私网地址和链路本地地址。访客不使用个人 sing-box 网关，仍可能受 Windows TUN、Docker 网络和宿主机出口影响。需要 UDP、SSH 或自定义端口的应用可能无法联网。
- **所有访客共享一套持久桌面。** 后来的人可以看到之前的文件、已登录账号和屏幕。请勿在访客桌面登录个人账号。两套容器仍共用 Docker 主机和系统资源，只向可信人员开放。面向不可信用户时请使用独立虚拟机或服务器。

**更新与维护**

从旧版升级后请重新双击启动器，才会看到新菜单。选 `1` 或 `3` 可以确认项目升级。选 `2` 只检查版本，不触发个人桌面的升级或重启。访客保留创建时使用的镜像，容器内的提权安装受限。若要换用升级后的镜像或更改 HTTPS 来源，请先保存工作、备份访客卷，选 `4` 停止访客。在 Docker Desktop 内确认 `goldcage-guest` 下的 `goldcage-guest-desktop` 和 `goldcage-guest-net` 已停止后，仅移除这两个容器，保留 `goldcage_guest_profile` 卷。选 `2` 重建并重新填写来源。容器可写层中 `/config` 以外的临时更改会丢失。

### Windows 启动时检查更新

**从旧版首次升级到可视化面板**　请先保存工作，保持原个人桌面和网关运行。将[新版 ZIP](https://github.com/ByteStripes/goldcage/archive/refs/heads/main.zip) 解压到另一目录，双击新包的 `Upgrade-Existing.cmd`。核对原目录后确认升级，完成后在原目录运行 `Start-GoldCage.cmd`，输入 `5`。旧版内置更新器只复制桌面和 Windows 文件，如已用它更新过，请再从新包运行一次升级程序以补齐面板文件。

也可以双击 `windows\launcher.bat` 打开面板。面板仅用于本机管理，请勿通过隧道或反向代理公开。它会识别已有个人实例和历史卷，接管前请核对目录、端口和卷名。访客专用项目、数据卷和端口由原启动菜单管理。

新建个人环境可按代理出口匹配地区和时区，后续启动时会核对锁定的 IP。旧项目原有的 `.env`、`compose.yaml` 和代理配置继续使用。升级程序同步面板、代理渲染脚本、网关入口脚本及示例文件，**不会自动给旧网关启用新版 nftables 规则**。如需迁移，请在备份后对照新版编排、挂载和代理路由标记一起核对，避免直接覆盖旧配置。

每次通过 **`Start-GoldCage.cmd`**、`windows\start.bat` 或新版桌面快捷方式选择 **1** 或 **3**，脚本会先启动或复用个人桌面，在打开窗口前检查 [ByteStripes/goldcage 的 main 分支](https://github.com/ByteStripes/goldcage/commits/main/)。直接访问浏览器地址或使用 Docker Desktop 启动容器会跳过这一步。

- **发现新版本**时会显示当前提交、目标提交和 GitHub 链接。请保存工作，输入 **Y** 并回车即可升级。直接回车或输入 **N** 会打开原桌面，下次启动再提示。
- **已经是最新版本**时直接打开桌面。检查失败、断网或 GitHub 限流时也可继续打开已部署的本地桌面。首次构建镜像仍需要联网。
- **执行升级**需要 PowerShell **7.4 或更高版本**。缺少时可运行 `winget install --id Microsoft.PowerShell --exact`，安装后重新启动。启动器不会静默安装 PowerShell 或静默应用仓库更新。

#### 旧版用户首次接入

1. 保持旧项目原位，用原启动器启动默认的 GoldCage 桌面。保存工作，让桌面和网关容器继续运行。
2. 把[新版本 ZIP](https://github.com/ByteStripes/goldcage/archive/refs/heads/main.zip) **解压到另一个目录**。双击新包的 **`Upgrade-Existing.cmd`**，核对显示的原项目路径和目标提交，输入 **Y** 并回车。不要把 ZIP 直接解压覆盖旧项目。
3. 成功后从**原项目目录**双击 `Start-GoldCage.cmd`。以后只用原目录的启动器即可。没有可靠版本标记的旧镜像首次迁移可能需要重建一次。

#### 升级范围与回滚

- 只跟踪这个 fork 的 `main`。确认后锁定提交、核对下载文件和镜像，不自动合并上游，也不执行 `git pull`。启动器用项目根目录的 `.goldcage-version.json` 记录已应用的提交和本机镜像 ID。
- 如果只有启动器或说明变化，更新标准 Windows 入口和 README，桌面继续运行。本地修改过的 README 会保留。检测到无法识别的自定义启动脚本、异常挂载或版本分叉时停止升级。
- 桌面组件变化时，先单独构建、显示实时进度并离线检查候选镜像。通过后才短暂停止桌面，**跳过 `/config` 备份**，直接使用原来的数据卷或外部目录重建桌面，并核对挂载。原网关继续运行，保留 `.env`、代理、DNS 和原共享目录，不修改 Clash。新版编排或网络模板有变化时保留原部署，按提示另行核对。
- 重建日志位于 `%LOCALAPPDATA%\GoldCageUpgrade\goldcage-时间戳\build.log`。升级器不再创建 `config.tar.gz`，也不另存 `.env`、代理和 DNS 配置。原有备份不会被删除。共享文件保留在原位置。第三方服务仍可能要求重新登录。
- 构建失败时原桌面继续运行。切换失败时会尝试恢复旧镜像、源码和启动文件。**回滚程序无法撤销应用已写入的数据或数据库迁移。** 若恢复未完成，请保留旧镜像和原数据卷。
- 旧版若仍停在第 4 步压缩资料，可按一次 `Ctrl+C`，等升级程序退出后用 PowerShell 执行 `docker start goldcage-desktop-1`。不要重启网关。若已经显示「资料备份已校验」或进入第 5 步，请等待切换结束。首次使用免备份流程需从新版 ZIP 解压到单独目录，运行其中的 `Upgrade-Existing.cmd`。使用旧启动器确认升级仍会执行旧的备份逻辑。

如果只想更新容器里的应用，可使用 `windows\update.bat`。若想用当前本地源码重建镜像，可使用 `windows\rebuild.bat`。这两个操作都不会拉取 fork 的新提交。

> **💡 懒得手动配？** 直接往上翻复制首屏的 **[🤖 AI 一键全自动部署提示词](#-支持-ai-一键全自动部署免手动配置)** 发给 Claude Code / Cursor / Codex / Antigravity 等本地 AI 助手即可全自动装好；以下是手动部署步骤。

### 1. 环境要求

- **macOS**（Apple Silicon / Intel）或 **Windows 10/11 64 位（WSL 2，测试版）**。主要在 macOS（Apple 芯片）上开发与长期测试；**Windows 支持（含 Windows `hostrun` 宿主机互通）目前为测试版（Beta）**，基础桌面脚本在 Windows 11 + Docker Desktop 4.55（WSL 2）上验证过，遇到兼容性问题欢迎提 Issue 反馈。
- 建议宿主机内存 **16 GB+**，Docker Desktop 默认推荐分配 **10 核 CPU / 8 GB 内存**（容器 `MEM_LIMIT=6g` 留出 2 GB 余量防 OOM；按需动态占用），磁盘剩余 **15 GB+**
- 已安装 **Docker Desktop** 和本机代理软件（Clash / Mihomo / sing-box / Karing 等支持 SOCKS5 的客户端）
- 本机浏览器建议使用 **Chrome** 或 **Edge**

> **拉取镜像提示**：如果宿主机网络无法直连 `lscr.io` / `ghcr.io`，请在 **Docker Desktop → Settings → Resources → Proxies** 中填写本机代理地址后重启 Docker Desktop。

### 2. 配置网络出口（两种模式可选，后期随时可换节点或切回端口）

**推荐直接双击 `mac/start.command`（Mac）或 `windows\start.bat`（Windows）**：首次启动时会自动询问选择网络出口方式：

- **选项 `[1]` 使用本机 / 局域网代理软件端口（默认，直接回车）**：填本机 Clash / Mihomo / v2rayN / Karing 等混合端口（如 `7890` 或 `192.168.1.10:7890`），请确保本机代理软件开启了**全局（Global）模式**。
- **选项 `[2]` 直接导入自建 VPN 节点链接或订阅链接（推荐多开或不想依赖本机代理时使用）**：直接粘贴节点分享链接（支持 `vless://`、`hy2://`、`hysteria2://`、`trojan://`、`vmess://`、`ss://`、`tuic://`、`socks5://`）或 `https://...` 订阅链接（支持 Base64 / Clash YAML / sing-box JSON，多节点订阅会列出清单供选择）。导入后容器内置 `sing-box` 直接以 **100% 纯全局模式**连接该节点（构建镜像阶段也会自动经该节点加速下载），**对本机 VPN 没有任何依赖、也不会对本机网络做任何改动**。

#### 后期如何更换节点链接，或切回本机代理端口模式？

我们不做死板限制，预留了 **3 种方式**，按习惯任选其一即可：

1. **双击脚本交互切换（最省心）**：双击 `mac/config.command`（Windows 双击 `windows\config.bat`）→ 选 `[1] 修改网络出口`，即可随时粘贴新节点/订阅链接，或选 `[1]` 一键切回本机端口模式（网关会自动热重启并做断流防漏校验，无需重装桌面）。
2. **直接改 `.env` 预留字段（适合熟悉配置的用户）**：打开项目根目录的 `.env`（多开实例为 `instances/<实例名>/.env`），直接修改顶部的预留字段后保存，下次运行 `start` 或 `rebuild` 时会自动识别变更、重新生成 `sing-box.json` 并热切换网关：
   ```env
   # port = 走本机/局域网代理端口（默认）；node = 容器直连独立 VPN 节点或订阅；custom = 手工维护 sing-box.json
   PROXY_MODE=node
   PROXY_PORT=7890
   PROXY_NODE_URL=vless://uuid@your-server:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=...#US-Node
   PROXY_SUB_NODE=
   ```
   *（想切回端口模式时，把 `PROXY_MODE` 改回 `port`、填好 `PROXY_PORT=7890` 保存即可。）*
3. **高阶完全手写 `sing-box.json`**：如果你熟悉 `sing-box` 想自己手写链式代理或复杂出站，只需在 `.env` 设 `PROXY_MODE=custom`，然后直接编辑 `proxy/sing-box.json`（多开为 `instances/<实例名>/sing-box.json`），脚本将完全保留你的自定义文件不再覆盖。

*(注：容器默认 `HOSTRUN_ENABLED=1` 开启宿主机互通，首次双击 `start` 时会自动填入本机共享目录并自动打通免密 SSH `hostrun`。若需手动复制模板，可执行 `cp .env.example .env && cp proxy/sing-box.json.example proxy/sing-box.json`。)*

> **macOS 快捷方式（推荐）**：首次直接双击 `mac/start.command` 时，脚本会自动生成 `.env` 和 `proxy/sing-box.json`、询问并实测代理端口、默认开启宿主机共享目录（`~/.agents/skills`、桌面、下载、`~/code`），并**自动将容器 SSH 公钥写入本机 `~/.ssh/authorized_keys`、一键打通 `hostrun`**（若系统尚未开启「远程登录」，会自动弹出系统设置共享面板并在你打开开关后 1 秒内自动接通）。
> 若 macOS 15+ 提示无法打开下载的脚本，可在项目目录执行一次：`xattr -dr com.apple.quarantine .`
>
> **Windows** 可直接用根目录的 `Start-GoldCage.cmd` 或 `windows\start.bat`。两者都使用上面的双击启动流程。Windows 桌面快捷方式会调用启动器，macOS 桌面图标直接打开浏览器窗口。手动删除图标后，启动器会保留这一选择。

### 3. 手动构建并启动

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
| **可视化多环境启动器（推荐 · 独立 App 窗口管理多环境/导入预检节点/一键操作 Claude）** | — | 双击 `mac/launcher.command`（运行后自动安装 **`/Applications/GoldCage.app`**） | 双击 `windows\launcher.bat`（运行后自动安装桌面与开始菜单 **`GoldCage`** 应用） | — |
| 启动桌面（已经在运行就直接打开窗口；有多套时会让你选一套或全部） | — | 双击 `mac/start.command`，之后也可以双击桌面图标 | 双击 `Start-GoldCage.cmd`，之后也可以双击桌面图标 | `docker compose up -d` |
| **本机原生终端直连 Claude Code（免开远程桌面，支持传参与 `--shell`）** | — | 双击或在终端运行 `mac/claude.command` | 双击或在终端运行 `windows\claude.bat` | `docker compose exec -u abc desktop box-claude` |
| 停止桌面 | — | 双击 `mac/stop.command` | 个人用 `windows\stop.bat`，访客用 `windows\stop-guest.bat` | `docker compose stop` |
| **新建一套（多开 · 支持各自导入独立节点 IP）** | — | 双击 `mac/new-instance.command` | 双击 `windows\new-instance.bat` | 见下文"一机多开" |
| **打通 / 刷新宿主机 SSH 互通（`hostrun`）** | 终端运行 `box-hostrun-setup` | 双击 `mac/hostrun.command` | 双击 `windows\hostrun.bat` | `docker compose exec -u abc desktop box-hostrun-setup` |
| **升级本仓库的 Windows 桌面和启动器** | — | — | 双击 `Start-GoldCage.cmd`，选 1 或 3，有更新时输入 `Y` | 在项目根目录执行 `.\Start-GoldCage.cmd` |
| **更新 T3 Code、Claude 和 Chrome** | 双击桌面 **`Update Claude`** | 双击 `mac/update.command` | 双击 `windows\update.bat` | `docker compose exec -u root desktop box-update` |
| 隐私与网络出口自检 | 终端运行 `box-check` | 双击 `mac/check.command` | 双击 `windows\check.bat` | `docker compose exec -u root desktop box-check` |
| **切换 VPN 节点链接 / 切回端口模式 / 修改共享目录** | — | 双击 `mac/config.command` | 双击 `windows\config.bat` | 编辑 `.env`（`PROXY_MODE` / `PROXY_NODE_URL` / `PROXY_PORT`） |
| 用本地源码重建镜像并刷新基础镜像 | — | 双击 `mac/rebuild.command`（先自动备份数据卷到 `~/goldcage-backups/`，失败自动回滚；加 `--check` 只检查） | 双击 `windows\rebuild.bat` | `docker compose build --pull` 后 `docker compose up -d` |

Mac 脚本也可以在终端里带实例名运行，例如 `mac/start.command work`、`mac/rebuild.command --check work`。命令行方式操作某一套时，加上项目名和它的 env 文件：`docker compose -p goldcage-work --env-file instances/work/.env <命令>`。

---

## 一机多开（多个账号）

同一台电脑可以同时运行多套 GoldCage。每套互相独立：
- **数据卷**：登录状态、Chrome 资料、Claude Code 各存各的，可以各登录一个账号；
- **端口**：默认实例用 3000，新实例从 3100 起自动分配，浏览器里分别打开；
- **身份**：主机名、硬件身份、machine-id 各自随机生成；
- **网络出口完全物理隔离**：每套拥有自己独立的 `sing-box` 网关容器，**强烈推荐多开时为每套环境分别选 `[2]` 导入各自独立的 VPN 节点链接**（例如默认实例导美国节点 A，`work` 实例导新加坡或英国节点 B），无需在宿主机开多个代理软件，即可实现两套环境的出口 IP、城市时区与英文地区 100% 物理隔离、绝不混用。

**新建与可视化管理（推荐用启动器）**：
- **图形化启动器一键管理**：Mac 双击 `mac/launcher.command`（运行一次后会在本机安装 **`/Applications/GoldCage.app`**，启动台 / Spotlight / 程序坞随时点开），Windows 双击 `windows\launcher.bat`（自动在桌面与开始菜单安装 **`GoldCage`** 应用）。在独立 App 窗口里可以直观看到当前共有几套 Claude 隔离环境及每套的绑定节点/端口、真实出口 IP、锁定城市与时区、硬件身份等完整属性；点「＋ 新建 Claude 隔离环境」粘贴 VPN 节点或订阅链接后，可先点 **「⚡ 一键预检」** 实测出口 IP 与城市时区再创建启动，并可直接在独立窗口内进入任意一套环境操作 Claude。
- **脚本快捷新建**：也可直接双击 `mac/new-instance.command`（Windows 双击 `windows\new-instance.bat`），输入名字（例如 `work`），选择 `[2]` 粘贴这套专属的 VPN 节点链接（或选 `[1]` 指定代理端口），脚本会自动生成 `instances/work/` 下的独立配置、自动匹配该节点所在城市时区并启动。后期想单独修改某一套的节点，在启动器点「更换节点/端口」、双击 `config` 或直接编辑 `instances/work/.env` 均可。

**内存**：每套空闲时约占 1–2 GB，打开 Claude 和 Chrome 后会更多。每多开一套，建议在 Docker Desktop 里多分配 4–6 GB，并按需调低各套 `.env` 里的 `MEM_LIMIT`。

**删除一套**（会永久删除这套的登录状态等数据，先确认不再需要）：
```bash
docker compose -p goldcage-work --env-file instances/work/.env down
docker volume rm desktop-work_config
rm -r instances/work
```

Windows 用户可用启动菜单的 `5` 管理多个个人实例，用 `2` 或 `3` 另开[独立访客桌面](#windows-个人与访客桌面)。每个账号都需要遵守 Anthropic 的使用条款。

---

## 首次使用

1. 打开 `http://127.0.0.1:3000`，桌面已内置 **`T3 Code (Beta)`**、**`Claude`**、**`Claude Code (Chrome)`**、**`Claude Duet`**、**`Google Chrome`**、**`Update Claude`**。
2. 打开 **Google Chrome**，托管策略会自动拉取安装官方 **Claude in Chrome** 插件，登录后即可使用。
3. 分别登录你的 **Claude Desktop**、**Claude Code** 和 **Claude Duet** 账号。
4. 运行一次自检（`box-check`），确认国内外出口 IP、DNS、时区与语言均符合预期。

---

## 宿主机互通：大脑在笼子，身体在真机（`hostrun`）

以下互通设置仅适用于个人桌面。GoldCage 内置并深度集成了 `claude-vm-hostrun`（跨机 SSH 算力、工具与 Skill 调度方案），**安装启动后默认即为打通状态**，支持 **macOS** 与 **Windows 10/11（测试版 / Beta）** 宿主机。

### 1. 设计思想：为什么把“大脑”和“身体”拆开？

| 角色 | 运行在哪里 | 负责什么 | 生命周期 |
|---|---|---|---|
| **大脑** | **Docker 容器（金丝笼）** | Claude 桌面版、Claude Code、Chrome、纯净美区英文环境、透明代理出口、随机设备身份；读代码、改代码、轻量操作 | 随时可重建、多开、换号，互不污染 |
| **身体** | **物理宿主机（Mac / Win）** | 代码仓库、全局命令行工具（`brew` / `winget` / `node` / `python` / `ffmpeg`）、共用 Skill 库（`~/.agents/skills`）、100% 原生 CPU 与独显算力 | 只有一份正本，长期保留，多实例共享 |

这样既保住了容器里的**账号环境纯净与网络防泄漏**，又彻底消除了传统虚拟机/容器算力缩水、无 GPU 直通、每开一套都要重装工具和 Skill 的痛点。多开多个实例（`mac/new-instance.command`）时，每个新“大脑”启动后会自动接上同一副“身体”。

---

### 2. 开箱自动打通机制（macOS 与 Windows 方案对比）

首次通过启动器启用互通后，宿主机脚本会自动生成容器专用 Ed25519 密钥、写入宿主机授权并运行 `box-hostrun-setup` 完成端到端自检，**全程无需手动复制粘贴 SSH 公钥**。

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
- **城市级时区、地区永久锁定与出口 IP 变动拦截**：
  - 首次构建/启动（或 `mac/new-instance.command` 新建多开实例）时，并发查询 3 个独立 GeoIP 库（城市级优先 + 多源多数投票）识别出口 IP 实际所在的**具体城市**，并精确同步该城市所属的 IANA 时区（**绝不按国家笼统一刀切**：如美国洛杉矶/硅谷 → `America/Los_Angeles`、达拉斯/芝加哥 → `America/Chicago`、纽约/迈阿密 → `America/New_York`；澳洲悉尼 → `Australia/Sydney`、布里斯班 → `Australia/Brisbane`、珀斯 → `Australia/Perth`；新加坡 → `Asia/Singapore`；英国伦敦 → `Europe/London`；奥地利维也纳 → `Europe/Vienna`），**界面与 Chrome 策略始终保持纯英文**。
  - **构建后环境锁定不动**：实例初始化完成后，地区与时区永久写入 `.env` 与数据卷 `/config/.region` 锁定，后续绝不自动跳变（如需使用另一国家节点，请新建独立多开实例）。
  - **不支持地区告警 & IP 变化先阻断**：检测到香港（`HK`）、中国大陆（`CN`）、俄罗斯（`RU`）等 Claude 不支持地区时立即告警拦截；后续每次启动若检测到代理出口 IP 与锁定的 `BOX_LOCKED_IP` 不同，会先阻断启动并暂停后台桌面容器，只有你明确输入确认接受 IP 变动风险后才会打开。
- **容器限制**：
  - Claude Desktop 的 **Cowork**（需 KVM 嵌套虚拟化）在 Docker 容器内不可用，建议直接用桌面里的 **Claude Code** 替代。
  - Docker Desktop for Mac 无物理 GPU 直通，重度编译或视频硬件转码可通过 `hostrun` 交给物理宿主机执行。
  - 仅绑定 `127.0.0.1:3000`；如需额外开启网页登录密码，可在 `compose.yaml` 的 `desktop.environment` 中添加 `CUSTOM_USER` 和 `PASSWORD`。

---

## Chrome 沙箱

桌面镜像里的 Chrome、Chromium 和 Claude Duet 使用浏览器沙箱。升级旧部署时，请重新构建桌面镜像并重建 `desktop` 服务，让 Compose 配置里的 seccomp 规则生效。打开 Chrome 后，访问 `chrome://sandbox`，检查 **Layer 1 Sandbox** 显示 **Namespace**，**Seccomp-BPF sandbox** 显示 **Yes**。

如果 Chrome 提示 `No usable sandbox` 或 `Operation not permitted`，请检查 Docker 是否允许普通用户创建用户命名空间，以及桌面服务是否已使用仓库自带的 seccomp 配置。

## T3 Code 原生桌面版

首次构建和使用 Windows 或 macOS 的重建脚本时，安装器从 [T3 Code 官方发布页](https://github.com/pingdotgg/t3code/releases/latest) 获取最新稳定版，跳过 nightly 和预发布版。它按镜像架构选择 amd64 或 arm64 的 Debian 包，核对官方 SHA-256、包名、架构和版本。查不到完整发布信息或校验失败时，构建停止，保留现有桌面。

打开 GoldCage 后双击 **T3 Code (Beta)**。已有 **T3 Code (GoldCage)** 图标也可继续使用。普通重启沿用现有镜像，不重复下载。

- **只更新当前容器的应用**。先退出 T3 Code，再双击桌面上的 **Update Claude**。此操作也会更新 Claude 和 Chrome。若只想更新 T3 Code，在容器终端运行 `sudo box-install-t3-code`。
- **把最新稳定版写入镜像**。先保存工作，在 Windows 运行 `windows\rebuild.bat` 或在 macOS 运行 `mac/rebuild.command`。这两个入口会刷新 T3 Code 的构建缓存，未变的其他依赖可继续使用缓存。
- **手工使用 Compose**。不带参数的重复构建可能复用旧层。在项目目录用 PowerShell 执行下面两行即可要求重新检查 T3 Code，构建成功后只重建桌面。需保持原有网关运行。

```powershell
docker compose build --build-arg "T3_CODE_REFRESH=$([guid]::NewGuid())" desktop
if ($LASTEXITCODE -eq 0) { docker compose up -d --no-deps --no-build --force-recreate desktop }
```

保留原有 `/config` 挂载。若遇到 `IncompatibleDatabaseError`，先退出应用并备份 `/config/.t3`，再安装与数据库迁移历史兼容的版本。不要删除数据库或修改迁移记录。

GoldCage 的默认容器权限无法启动 T3 Code 的 Chromium 沙箱，所以桌面入口为 T3 Code 单独传入 `--no-sandbox`。这会降低渲染进程隔离性。请在可信项目中使用。

## 许可证

镜像内的版权声明和许可证链接见 `/usr/local/share/doc/goldcage/copyright`。

本项目自己的代码、脚本、配置和文档，由 **[PolyForm Noncommercial License 1.0.0](LICENSE)** 与 **[禁止 AI 训练语料附加协议（LICENSE-NO-AI-TRAINING）](LICENSE-NO-AI-TRAINING)** 共同授权（SPDX：`PolyForm-Noncommercial-1.0.0 AND LicenseRef-GoldCage-No-AI-Training-1.0`）。这是"源码公开、禁止商用、且禁止作为 AI 训练语料"的许可证，不属于 OSI 定义的开源许可证。

**允许（免费）：**
- 个人使用：个人学习、研究、实验、测试、爱好项目、私人娱乐（包括个人在本地使用 AI 编程助手读取本仓库辅助自身部署与排障），前提是没有预期的商业用途且不用于模型训练；
- 非营利机构使用：慈善组织、教育机构、公共研究机构、公共安全或卫生机构、环保组织、政府机构的非商用日常使用（不含 AI 模型训练与数据集构建）；
- 在上述用途范围内复制、修改、二次分发，但必须同时附上 [LICENSE](LICENSE) 与 [LICENSE-NO-AI-TRAINING](LICENSE-NO-AI-TRAINING) 全文（或其网址），并保留开头以 `Required Notice:` 开头的版权与禁训声明行。

**不允许：**
- **任何形式的 AI / 机器学习训练用途（无论商用或非商用）**：严禁将本仓库的任何代码、脚本、文档或衍生内容用于大模型/代码模型/机器学习模型的预训练、微调、蒸馏、RLHF、合成数据生成，或抓取收录进任何 AI 训练语料库与数据集（详见 [LICENSE-NO-AI-TRAINING](LICENSE-NO-AI-TRAINING)，已声明保留全部 TDM 文本与数据挖掘权利）。
- **任何商业用途**：例如公司或个人用它开展业务、拿它做付费服务或付费产品、把它或修改版出售或打包出售。公司内部用于业务也算商业用途。

许可细节见 [LICENSE](LICENSE) 和 [LICENSE-NO-AI-TRAINING](LICENSE-NO-AI-TRAINING)。

### 形象素材

「Claude 大小姐 · 金丝笼」的图片来源见[素材说明](docs/assets/README.md)。这些图片不包含在代码许可证里。

### 第三方软件

本仓库只包含 GoldCage 自己的脚本、配置和文档，不包含任何第三方程序。构建镜像时，会从各自的官方来源下载并安装下列软件。它们各自遵循自己的许可证或服务条款，不受本项目许可证约束，也不因本项目而获得额外授权：
- LinuxServer.io 的 `webtop` 底座镜像，以及其中的 Selkies、XFCE、Debian 软件包；
- `ghcr.io/sagernet/sing-box`；
- Claude 桌面版、Claude Code（Anthropic）和 Claude in Chrome 插件；
- Google Chrome（arm64 上可能改装 Chromium）；
- GTK 等编译 keysync 模块时用到的系统库。

使用 Claude 和 Chrome 时，需要遵守 Anthropic 和 Google 各自的服务条款。
