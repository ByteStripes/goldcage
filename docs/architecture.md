# GoldCage 技术架构

这份文档说明 GoldCage 由哪些部分组成、每一层怎么隔离、数据和流量怎么走，以及目前已知的限制。部署步骤见 [README](../README.md)。

## 1. 设计目标

- **把 Claude 关进一个干净的桌面。** Claude 桌面版、Claude Code、Chrome 都运行在 Docker 容器里的 Linux 桌面中，用户在本机浏览器里操作这个桌面。
- **环境随出口 IP 初始构建并永久锁定 + 变动阻断。** 首次构建/启动或新建多开实例时，自动根据代理出口 IP 所在国家与城市匹配时区与地区格式（界面语言始终锁定纯英文），写入实例 `.env` 与数据卷 `/config/.region` 后**永久锁定不再变动**；若检测到 Claude 不支持地区（如 `CN` / `HK` / `MO` / `RU` 等）或后续启动时发现出口 IP 变动，自动先阻断启动并告警，仅在用户确认接受风险后才打开。
- **网络只走代理。** 容器的全部流量都经宿主机的代理出去，代理断了就断网，不会退回直连。
- **重活交回宿主机（默认打通，可一键切纯隔离）。** 默认通过 `hostrun` 把编译、硬件转码、全局工具与共用 Skill 库交给物理宿主机（macOS 或 Windows）原生执行（"大脑在容器，身体在宿主机"）。这一项会改变隔离边界，见第 9、10 节。

## 2. 总体结构

```
宿主机（macOS / Windows 10/11 测试版）
 ├─ 浏览器 ──► http://127.0.0.1:3000（Selkies 网页客户端，双向剪贴板与文件传输）
 ├─ 代理软件：SOCKS5 端口（例如 7890）
 ├─ SSH 服务 sshd（默认打通 hostrun：macOS 远程登录 / Windows 自带 OpenSSH Server）
 └─ Docker Desktop 的 Linux 虚拟机
     ├─ net 容器（ghcr.io/sagernet/sing-box）
     │    持有 NET_ADMIN 和 /dev/net/tun；整个网络命名空间归它
     │    对外只发布 127.0.0.1:3000
     └─ desktop 容器（goldcage-desktop，本仓库构建）
          network_mode: service:net（共用 net 的网络，自己没有网卡，也没有网络权限）
          Selkies → Xvfb :1 → XFCE → Claude 桌面版 / Chrome / Claude Code
          /config                          ← 数据卷（DATA_VOLUME，每套一个）
          /skills、/workspace/{Desktop,Downloads,code} ← 宿主机共享目录（默认映射；纯隔离模式下为空占位卷）
```

### 组成部分

| 部分 | 来源 | 作用 |
|---|---|---|
| `ghcr.io/sagernet/sing-box` | 直接拉取 | `net` 容器：TUN 透明代理网关 |
| `lscr.io/linuxserver/webtop:debian-xfce` | 直接拉取 | 底座：Debian + XFCE + Selkies，只用来构建，不直接运行 |
| `goldcage-desktop` | `desktop/Dockerfile` 本地构建 | `desktop` 容器：在底座上加装 Claude 桌面版、Chrome、字体、脚本、keysync |
| 数据卷（`DATA_VOLUME`，新安装默认 `desktop_config`） | `docker volume create` | 挂在 `/config`：登录状态、Chrome 资料、Claude Code、SSH 密钥、身份文件（`.machine-id`、`.identity`） |
| `proxy/sing-box.json` | 由 `.example` 复制 | 网关配置：上游代理端口、DNS、路由 |
| `.env` | 由 `.env.example` 复制 | 端口、内存上限、缩放倍率、共享目录、伪造机器信息 |

## 3. 网络层

**流量路径**：desktop 里任何程序发出的连接 → `tun0`（sing-box，gVisor 协议栈，`auto_route` + `strict_route`）→ SOCKS5 → 宿主机 `host.docker.internal:<端口>` → 宿主机代理 → 互联网。

- **DNS**：`/etc/resolv.conf` 以只读方式挂载为 `1.1.1.1 / 8.8.8.8`。sing-box 劫持所有 DNS 查询，改用 1.1.1.1 的 DoH，并经代理发出；只查 IPv4。只有 `host.docker.internal` 用本地解析。
- **DNS 乐观缓存**（`dns.optimistic`，需要 sing-box 1.14 及以上）：缓存过期的记录先照常返回，同时在后台刷新，最多沿用 1 小时。宿主机代理短暂不可用时，常用域名照样能解析；代理一恢复，连接就能立刻建立，程序不会因为 DNS 失败（`EAI_AGAIN`）而放弃。
- **改了 `proxy/sing-box.json` 后**：执行 `docker kill -s HUP goldcage-net-1` 就能热加载。不要重启 `net` 容器，桌面容器共用它的网络，重启会把桌面一起断网。
- **断流保护**：出口只有 `upstream-proxy` 一个，没有 `direct`。宿主机代理一断，容器就断网，不会退回直连暴露真实 IP。
- **改不了路由**：desktop 容器没有 `NET_ADMIN`，用 sudo 也改不了路由、关不掉 TUN。程序里也没有 `HTTP_PROXY` 之类的明文代理变量。
- **WebRTC**：Chrome 和 Claude 桌面版的启动参数里带 `--force-webrtc-ip-handling-policy=disable_non_proxied_udp`。
- **直连例外**：`127.0.0.0/8`、`172.16.0.0/12`（Docker 内部网络）、`192.168.65.0/24`（Docker Desktop 的宿主机地址段）不进 TUN。访问宿主机代理和 SSH 要靠这条路，代价是宿主机上对这些地址监听的服务，容器都能访问。

### 代理协议：运行时 SOCKS5，构建时 HTTP

| 阶段 | 协议 | 谁在用 | 配置 |
|---|---|---|---|
| 运行时（容器里所有程序上网） | SOCKS5 | sing-box 网关，经 tun0 接住全部流量后转给宿主机代理 | `proxy/sing-box.json` 的 `outbounds[0]` |
| 构建镜像时（下载 Claude 桌面版、Chrome、apt 包） | HTTP | 构建过程中的 apt、curl，通过 `HTTP_PROXY` 等构建参数 | `.env` 的 `PROXY_URL` |

- **运行时为什么用 SOCKS5**：网关在网络层接管所有流量，交给上游的不只是网页，还有 git 的 SSH（22 端口）、WebSocket、各种 API。SOCKS5 是与内容无关的通用转发，任意端口的 TCP 都能转，协议本身也支持 UDP。HTTP 代理只能用 CONNECT 隧道转非网页流量，不支持 UDP，有的还只放行 443 端口。
- **运行时为什么不用 `HTTP_PROXY` 环境变量**：有的程序不读它，会绕过去直连；有的程序会把它暴露出去。在网络层强制接管不依赖程序配合，断流保护才可靠。
- **构建时为什么用 HTTP**：构建用的临时容器里没有 sing-box，只能靠环境变量告诉 apt、curl 走代理，这些工具对 `http://` 代理支持最普遍。
- **对代理软件的要求**：
  - 代理软件运行在本机，`server` 固定为 `host.docker.internal`。在容器里看，`127.0.0.1` 是容器自己，不是宿主机。
  - 默认用同一个端口既当 SOCKS5、又当 HTTP，所以需要"混合端口"。Clash / Mihomo、Karing、v2rayN 等软件的默认端口就是这种。
  - 如果你的软件把两种协议分在两个端口：`sing-box.json` 填 SOCKS5 端口，`PROXY_URL` 填 HTTP 端口。
  - 不支持带账号密码的上游，需要的话手动在 `outbounds[0]` 里加 `username` / `password`。
  - 代理在局域网另一台机器上时，把 `server` 和 `PROXY_URL` 改成那台机器的地址，那台机器的代理要允许局域网连接。首次运行 `start` 或新建实例时直接填 `IP:端口` 即可。已实测：Windows 11 用局域网里 Mac 上的 Karing。
- **UDP**：能不能经 SOCKS5 转出去，取决于代理软件对 SOCKS5 UDP 的支持。在维护者的环境里（macOS + Karing）实测 UDP 转不出去。影响很小：
  - Claude、Chrome、git 都走 TCP；
  - DNS 走 DoH（TCP），不受影响；
  - 网页的 QUIC（HTTP/3）会自动退回 TCP；
  - 只有网页语音、视频通话这类必须走 UDP 的功能用不了。
  
  断流保护仍然有效，UDP 不会绕开代理泄露出去。

## 4. 环境与身份层

| 项目 | 做法 | 位置 |
|---|---|---|
| 时区 / 地区 / 语言 | 首次构建/初始化时按代理出口 IP 自动探测国家与 IANA 时区（如 `Asia/Singapore` + `en_SG.UTF-8`、`Europe/London` + `en_GB.UTF-8`、`Europe/Vienna` + `en_GB.UTF-8`、`America/Los_Angeles` + `en_US.UTF-8`），界面语言始终保持纯英文；一旦写入 `/config/.region` 与 `.env` 即**永久锁定不再变动**。每次启动校验 `BOX_LOCKED_IP` 与受支持地区，发现 IP 变化或不支持地区先阻断告警 | `region.sh`、`05-locale-proxy`、`mac/lib-instance.sh`、`windows/goldcage.ps1` |
| machine-id | 每台安装首次启动随机生成，存为 `/config/.machine-id`，每次启动复制到 `/etc/machine-id` | `10-identity` |
| 主机名 | 启动脚本首次运行时随机生成（常见英文名加常见后缀，例如 `maya-desktop`），写进 env 文件的 `BOX_HOSTNAME`，之后不再变。容器没有改主机名的权限，所以必须在宿主机上、容器创建前定下来 | `mac/lib-instance.sh`、`compose.yaml` |
| 硬件身份 | 容器首次启动时，从常见商用机型（Dell OptiPlex、联想 ThinkCentre、惠普 EliteDesk / ProDesk、华硕 PN 等）里随机选一款，按该厂商真实的格式生成序列号，UUID 随机，存进 `/config/.identity`（仅 root 可读），之后每次启动沿用 | `10-identity` |
| DMI 覆盖 | 只有 Docker 虚拟机提供 DMI 时才用到：启动脚本检测到后启用 `compose.dmi.yaml`，用 tmpfs 盖住 `/sys/devices/virtual/dmi/id`，写入上面那套硬件身份。Docker Desktop for Mac 的虚拟机没有 DMI，这一层不起作用 | `compose.dmi.yaml`、`10-identity` |
| 会话环境变量 | 桌面会话启动前，清掉容器配置、Selkies 画面参数和底座内部变量（`SELKIES_*`、`TITLE`、`LSIO_*`、`S6_*` 等），并从 PATH 去掉底座内部目录。身份信息和宿主机路径根本不再通过环境变量传进容器 | `desktop/root/defaults/startwm.sh` |
| 卷名与占位目录 | 卷名会出现在 `/proc/self/mountinfo` 里，新安装用通用名字；未设置的共享目录挂空的命名卷（`scratch-*`），不挂宿主机路径 | `compose.yaml` |
| 网页标题 | `UI_TITLE`（默认 `Desktop`），也是 Chrome"安装为应用"时的默认名字。它也会出现在 Selkies 进程的环境里，所以默认不用项目名；安装时可以在 Chrome 的对话框里改名 | `compose.yaml` |
| 硬件可见性 | 容器看到的是 Docker 虚拟机：CPU 没有型号，核数和内存是虚拟机分配的；没有 Wi‑Fi、蓝牙设备 | Docker Desktop |
| Chrome 语言与同步 | 托管策略按当前地区自动匹配纯英文 `ApplicationLocaleValue`（`en-US` 或 `en-GB`）、`ForcedLanguages`（如 `["en-SG","en-GB","en"]`）与 `SpellcheckLanguage`，禁止同步 `preferences` | `region.sh`、`05-locale-proxy`、`box-update` |
| Chrome 首选语言 | 每次启动按 `/etc/default/locale-region` 同步 `Preferences` 里的 `accept_languages`（纯英文）并清掉账号同步带进来的中文项 | `30-user-setup` |
| 输入法 | 容器里不运行任何输入法进程（fcitx5 已安装，但默认不启动）。中文由宿主机的输入法组字，经 Selkies 送进来 | `30-user-setup`、第 7 节 |

**为什么这样随机。** 代码一开源，所有人都知道默认值和生成规则。所以要求是三条：
- **每台都不一样**：不能所有安装共用一套固定值，那样等于给所有用户打了同一个标签；
- **每个值都像真的**：不用 `box-3f9a` 这类一眼可识别的格式，取值范围要足够大，不能窄到让范围本身成为特征；
- **同一台永远不变**：每次启动都换反而可疑，还会被当成新设备。

旧安装的 env 文件里如果写的是明确的值，保持不变；如果还是旧版本的固定默认值（例如主机名 `debian-desktop`），下次启动时会换成随机生成的值。

`box-check`（在容器里以 root 运行）会把以上各项逐一查一遍：DMI、网卡与 MAC、硬件设备、挂载路径里有没有真实用户名、权限、时间与地区、网络与代理连通。第 8 部分"身份与特征"会检查主机名、硬件身份、卷名、网页标题、会话环境变量，以及有没有带项目名的文件，发现开源后人人都知道的默认值时直接报警。

## 5. 权限层

- desktop 不是特权容器，没有挂载 `docker.sock`，也没有直通任何设备。
- 容器里 sudo 不用密码，但即使是 root，也只有 Docker 默认的 14 项能力：没有 `SYS_ADMIN`、`NET_ADMIN`、`SYS_TIME`、`SYS_PTRACE`、`SYS_MODULE`。所以 root 也卸载不了 DMI 覆盖层，改不了路由和系统时钟。
- 桌面使用基于 Moby 默认配置的 seccomp 规则，另外允许 Chromium 用户命名空间沙箱所需的少量 `clone` 和 `unshare` 调用。网关沿用 Docker 默认配置。规则和来源见 `desktop/seccomp/`。
- 内存上限由 `MEM_LIMIT` 控制（建议设为 Docker 虚拟机内存减 2 GB），`/dev/shm` 为 2 GB。

## 6. 桌面与串流层（Selkies）

- 底座镜像用 [Selkies](https://github.com/selkies-project) 把桌面串流到浏览器：`Xvfb :1` 上运行 XFCE，Selkies 抓取画面，用 x264 多线程 60 帧编码并通过 WebSocket 推给浏览器（默认动态画面走 4:2:0 以启用宿主机浏览器 WebCodecs GPU 硬件解码，画面静止瞬间通过 `PAINTOVER` `CRF 12` 自动补发极清文字帧；高配机器可通过 `BOX_FULLCOLOR=true` 开启全程 4:4:4）；键盘鼠标事件反方向送回，用 XTEST 注入 X；剪贴板开启双向无缝同步与二进制图片传输（`SELKIES_ENABLE_BINARY_CLIPBOARD=true`）。
- 画面参数都在 `compose.yaml` 里，以 `SELKIES_*` 开头。`BOX_SCALE=2` 时，桌面按 2 倍 HiDPI 渲染，适合 Mac Retina 屏与 Windows 2K/4K（125%–200%+ 缩放）高分屏。
- **固定像素密度**：Selkies 的网页客户端默认用"浏览器窗口尺寸 × 显示器像素密度"作为远程分辨率。浏览器在 Retina 屏（密度 2）和普通屏（密度 1）之间拖动时，分辨率会在 3024×1820 和 1512×910 之间来回跳；桌面程序的缩放倍率是固定的，所以界面会忽大忽小，分辨率变大后旧窗口也不会跟着变，多出来的区域是黑的。现在的做法是：
  - 镜像构建 `web-fixed` 网页客户端，在页面开头把 `devicePixelRatio` 固定为桌面缩放倍率（`GDK_SCALE`，来自 `BOX_SCALE`）。
  - `40-desktop` 启动时把 `web-fixed` 写进 `SELKIES_WEB_ROOT`。
  - 结果是窗口无论放在哪块屏上，远程分辨率都一样，界面大小一致；普通屏上画面按 2 倍分辨率渲染再缩小显示。实测：像素密度 1 和 2 的浏览器请求的分辨率相同。
- 端口：Selkies 在容器里监听 3000（HTTP）和 3001（HTTPS），只有 3000 经 `net` 容器发布到宿主机的 `127.0.0.1`。
- 访问地址：网页客户端解码画面要用浏览器的 WebCodecs，它只在"安全上下文"里可用。所以用 HTTP 访问时，只能用 `http://127.0.0.1:3000` 或 `http://localhost:3000`；换成局域网 IP 或其他主机名，页面会提示需要 HTTPS。
- 访问控制沿用底座的默认值：不需要登录（`SELKIES_ENABLE_BASIC_AUTH=false`），允许任意来源（`SELKIES_ALLOWED_ORIGINS=*`），开着命令通道（`SELKIES_COMMAND_ENABLED=true`）。见第 10 节。

## 7. 输入链路与 keysync

1. 宿主机输入法组好字。Selkies 网页客户端先把拼音字母逐个发到桌面，再发退格删掉，最后发汉字。
2. 键盘布局里没有汉字。Selkies 从约 15 个空闲 X 键码里挑一个，临时绑成这个汉字，约 26 ms 后按下。
3. 应用通过 GTK 输入法上下文把按键翻译成文字。

应用主线程卡顿时，第 3 步会用到过期的键码表，造成错字或丢字。镜像内置的 GTK 输入法模块 **keysync**（`desktop/keysync/im-keysync.c`，`ENV GTK_IM_MODULE=keysync`）会在每次按键时向 X 服务器查询当前的绑定，从而消除错字。卡顿还会让 Chrome 把轮换中的某个键码一直认成 Meta 键，绑在它上面的字每次都丢；keysync 把这类字推迟到键抬起后再提交，测试台里不再丢字。详见 [input-drop.md](input-drop.md)，复现工具在 `tools/input-repro/`。

## 8. 应用层

| 应用 | 安装方式 | 说明 |
|---|---|---|
| T3 Code | 构建时从 GitHub Releases 获取官方最新稳定版 .deb，验证 SHA-256、版本、架构和包名 | 重建脚本刷新版本检查，安装包可复用 BuildKit 缓存。应用运行时会跳过手动更新 |
| Claude 桌面版 | 官方 apt 源，构建时校验签名指纹 | 启动参数 `--password-store=gnome-libsecret`，登录令牌存在空密码的 GNOME 钥匙环里（自启动时解锁） |
| Claude Code | 首次启动时，用官方脚本以普通用户身份装进 `/config/.local` | 装在数据卷里，可以自己更新；桌面图标"Claude Code (Chrome)"会带 `--chrome` 启动 |
| Google Chrome | 官方 apt 源（arm64 没有官方包时退回 Chromium） | 托管策略强制安装 Claude in Chrome 插件；启动参数 `--password-store=basic` |
| Claude Duet | Chrome `--app` 方式打开 `https://claude.ai/duet` | 只是一个启动器 |

T3 Code 由 `box-desktop-setup` 在桌面上创建或复用图标。其余主要入口由 `box-launchers` 写入 `/config/.local/share/applications` 和桌面。Chrome、Chromium 和 Claude Duet 使用浏览器沙箱。Claude 桌面版和 T3 Code 保留原有的 Electron 兼容参数。见第 10 节。

## 9. 宿主机通道（hostrun，默认开启，支持 macOS 与 Windows 测试版）

基于 `claude-vm-hostrun` 实现，首次运行 `mac/start.command` 或 `windows\start.bat` 时默认自动打通（在 `.env` 中设 `HOSTRUN_ENABLED=0` 或运行 `config` 脚本选 `n` 可切回纯隔离模式）。使用方法见 [README](../README.md) 的"宿主机互通"一节。

- **自动建立（免手工拷公钥）**：
  - **容器侧**：`box-hostrun-setup --print-pubkey` 在 `/config/.ssh` 生成每套实例独立的 Ed25519 密钥。
  - **macOS 宿主机侧**：`mac/lib-instance.sh`（及 `mac/hostrun.command`）检测本机 22 端口（未开时自动拉起系统设置共享面板并轮询等待），将公钥幂等写入 `~/.ssh/authorized_keys`，再调用容器内 `box-hostrun-setup` 通过 SSH 执行 `setup-host.sh`：安装 `tmux`、在 `~/.zshenv` 保存交互登录 `zsh` 的 `PATH` 与环境变量快照、创建 `~/.cache/vmjobs`，并默认启用 `--keychain on`（安装桌面会话 LaunchAgent `com.claude-vm-hostrun.tmux`，使任务能读取 macOS 钥匙串）。
  - **Windows 宿主机侧**：`windows/goldcage.ps1`（及 `windows\hostrun.bat`）在首次发现免密未通时通过一次 UAC 提权，自动启用并启动 Windows 自带 `OpenSSH.Server`（`sshd`）、放行防火墙 TCP 22 端口、同时写入 `%USERPROFILE%\.ssh\authorized_keys` 与管理员组专用的 `C:\ProgramData\ssh\administrators_authorized_keys`（用语言无关的系统 SID `*S-1-5-18` 与 `*S-1-5-32-544` 锁定严格 ACL）。随后 `box-hostrun-setup` 自动识别宿主机为 Windows，部署 `setup-host.ps1` 与 `~/.config/claude-vm-hostrun/hostjob.ps1`，采集 CPU / 内存 / 独显型号并回传。
- **跨平台执行与防断线守护**：
  - **路径自动换算**：`hostrun <命令>` 自动将容器当前工作目录（及 `--shim` 转发命令中的共享路径参数）换算为宿主机路径，同时支持 UNIX 路径（`/Users/...`）和 Windows 盘符路径（`C:/...`、`D:/...`，大小写不敏感与正反斜杠自动归一）。`box-hostrun-setup` 也能直接从 `/proc/self/mountinfo` 识别 macOS `virtiofs`（`/run/host_mark/*`）和 Windows WSL 2 `drvfs`（`/run/desktop/mnt/host/<盘符>`）挂载源，并自动过滤 `scratch-*` 空占位卷。
  - **macOS / Linux 守护**：任务在宿主机独立的 tmux 服务（`tmux -L vmjobs`）中运行。
  - **Windows 守护**：任务通过 `powershell.exe -EncodedCommand`（UTF-16LE Base64，规避 `cmd.exe` 转义差异与 8191 长度限制）调用宿主机本地 `hostjob.ps1`，再经 WMI `Win32_Process.Create` 拉起脱离 `sshd` 会话的独立后台进程，无需 WSL 发行版或 `tmux`；多参数调用通过 `__ARGV__` 逐项 Base64 无损直传，单字符串命令在 Windows PowerShell 5.1 下遇到 `&&` / `||` 时自动降级调度 Git Bash 或 `cmd.exe`，`--kill` 调用 `taskkill /T /F` 清理完整进程树。
  - 两端均支持前台实时流式输出（stdout / stderr 分离、NamedPipe 标准输入转发）、本地超时或断线后后台继续运行，并用 `--ls`、`--attach`、`--wait -T`、`--log -f`、`--kill`、`--clean` 统一管理。
- **给 Claude 的说明与多实例身体共享**：`box-hostrun-setup` 按识别到的宿主机系统渲染全局 `~/.claude/CLAUDE.md` 和 `claude-vm-hostrun` skill；宿主机全局工具可通过 `hostrun --shim <命令>` 映射进容器，宿主机 `~/.agents/skills`（挂在 `/skills`）通过 `hostrun --link-skill` / `hostrun --sync` 记入宿主机 `~/.config/claude-vm-hostrun/manifest` 清单，多开实例自动同步共用。

## 10. 安全模型与已知限制

GoldCage 防的是：Claude 和它打开的网页通过常见途径读到宿主机的硬件、网络和地区特征。它**不是**防御恶意代码的沙箱。下面几处边界需要使用者心里有数：

1. **默认开启 hostrun 后，容器对宿主机有完整的命令执行权限。** 默认生成的 SSH 密钥没有 `command=` 或 `restrict` 限制。容器里任何程序（包括 Claude，或被网页攻破的浏览器）都能以你的当前用户身份在宿主机上执行任意命令，读到真实硬件、文件和网络信息；同时 `box-hostrun-setup` 会把宿主机用户名和硬件配置（CPU、核数、内存、显卡）写进 Claude 读取的全局 `CLAUDE.md`，且共享目录挂载在 `/proc/self/mountinfo` 中包含宿主机路径。

   需要完全不碰真机的隔离时，可在首次启动或运行 `mac/config.command` / `windows\config.bat` 时输入 `n` 切为**纯隔离模式**（`HOSTRUN_ENABLED=0`，不挂真机目录、不连真机 SSH）；或者在宿主机 `authorized_keys`（Windows 管理员为 `C:\ProgramData\ssh\administrators_authorized_keys`）里用 `restrict,command="<白名单脚本>"` 限制这把密钥。
2. **网页桌面没有登录验证。** 端口只绑定 `127.0.0.1`，局域网连不上，但宿主机上任何程序都能连到 3000 端口，操控桌面并通过命令通道执行命令。宿主机浏览器里打开的网页能不能连过来，取决于浏览器自己的本地网络保护。需要时，可以在 `compose.yaml` 的 `desktop.environment` 里设置 `CUSTOM_USER` / `PASSWORD`，把 `SELKIES_ALLOWED_ORIGINS` 限定为 `http://127.0.0.1:3000`，并设 `SELKIES_COMMAND_ENABLED=false`。
3. **Chrome 沙箱依赖 Docker 内核的非特权用户命名空间。** 可以访问 `chrome://sandbox` 检查 Layer 1 Sandbox 为 Namespace、Seccomp-BPF sandbox 为 Yes。Claude 桌面版与 T3 Code 的 Chromium 沙箱仍由 `--no-sandbox` 关闭。
4. **中文输入丢字只在测试台里验证过。** keysync 在测试台（Google Chrome）里已经做到 0 丢字，Claude 桌面版（Electron）上的效果要靠日常使用确认，见第 7 节。
5. **宿主机切换网络时，容器会断网一两分钟。** 插拔网线、换 Wi‑Fi 时，一些代理软件（例如 Karing）会重启自己的代理核心；重启期间，它给容器用的 SOCKS 端口不可用。容器只能走代理（断流保护），所以这段时间完全断网，正在进行的 Claude 请求会失败，需要重发。DNS 乐观缓存能缩短恢复时间，但无法消除这段断网。如果代理软件有"网络变化时重启核心"之类的选项，关掉它最有效。
6. **底座镜像没有固定版本**（`debian-xfce` 标签会变）。每次构建可能拿到新的 Selkies 和底座，行为可能随之变化。
7. **启动时不自动重建镜像。** 双击桌面上的「Update Claude」或运行 `update` 脚本可更新当前容器里的 T3 Code、Claude 和浏览器。重建容器后应用版本由镜像决定。使用 `rebuild` 脚本构建新镜像时会重新检查 T3 Code 最新稳定版。
8. **Windows 版目前为测试版（Beta），且图形脚本只管理默认实例**，多开请用命令行。macOS（Apple 芯片）是主力开发与测试平台；Windows 基础脚本在 Windows 11 上验证过，Windows 原生 OpenSSH / PowerShell `hostrun` 互通处于测试阶段。
9. **有些特征去不掉。** 容器毕竟是 Docker 里的远程桌面：Docker Desktop 的 `linuxkit` 内核、linuxserver 底座的用户名 `abc` 和 `HOME=/config`、Xvfb 和 Selkies 进程、软件渲染的 WebGL、装着中文字体，这些都看得出来。它们说明的是"这是 Docker 里的远程桌面"，而不能单独指向 GoldCage。另外，项目开源后，镜像里的脚本名（`box-*`、`hostrun`）谁都知道，主动翻文件系统的程序总能认出来。去特征化的目标是：遥测常收集的标识（主机名、machine-id、硬件身份、环境变量、卷名）每台随机、不带项目名，而不是让容器和真机无法区分。
10. **旧安装的数据卷名还是 `claudebox-home`**，会出现在挂载信息里。想改名需要迁移数据：停止这套 → 新建一个通用名字的卷并把数据复制过去 → 在 env 文件里设置 `DATA_VOLUME` → 启动。`box-check` 会对此报警。

## 11. 启动与运维流程

**容器启动顺序**（linuxserver 的 s6 初始化）：
1. `05-locale-proxy`：锁定时区和语言；
2. `10-identity`：生成或恢复 machine-id 和硬件身份（`/config/.identity`），有 DMI 时写入覆盖层；
3. `30-user-setup`：配置 sudo，首次安装 Claude Code（只在数据卷里还没有时），生成启动器、自启动项和 HiDPI 设置，修正 Chrome 语言；
4. Selkies 启动 `Xvfb :1` 和 XFCE。XFCE 自启动项负责解锁钥匙环、标记启动器为可信、预占几个特殊键码，以及在屏幕尺寸跟着浏览器窗口变化后让桌面按新尺寸重画（`desktop-resize-watch`）。

启动时不运行 `box-update`，也没有定时升级；升级只由用户触发，见上文第 10 节第 7 条。

**宿主机脚本**（`mac/`、`windows/`）：

| 脚本 | 作用 |
|---|---|
| `start` | 已经在运行就检查一次 `hostrun` 并直接打开桌面窗口。否则：首次运行时从模板生成 `.env` 和 `sing-box.json`，询问代理（本机代理只填端口，局域网代理填 `IP:端口`，填完当场实测连通）、数据目录与宿主机互通目录（默认开启） → 必要时启动 Docker Desktop → 有多套时让你选一套或全部 → 补齐主机名和卷名 → 只有本机还没有镜像时才构建 → 检测 DMI → `docker compose up -d` → **自动完成宿主机 SSH 免密授权与 `box-hostrun-setup` 对接** → 打开浏览器 → 第一次成功后在桌面放「GoldCage 金丝笼」图标 |
| `claude` | 在本机原生终端直接进入容器内清洗过环境变量的官方 `claude` CLI（或 `--shell` 进入交互式 `bash`）；容器未运行时自动后台拉起且不打开浏览器，宿主机当前目录位于共享目录内时自动换算到容器 `/workspace/*` |
| `hostrun` | 一键打通、修复或刷新宿主机 SSH 互通（Mac 自动写 `~/.ssh/authorized_keys` 并刷新 `zsh` 环境快照；Windows 自动安装启动 `OpenSSH.Server`、配置 `administrators_authorized_keys` 严格 ACL 并部署 PowerShell 任务引擎），同时同步宿主机共用 Skill 清单 |
| `new-instance`（仅 Mac） | 新建一套：生成 `instances/<名字>/` 下的 env 和 sing-box 配置（新端口、随机主机名、独立数据卷、可选不同的代理）→ 启动并自动接上宿主机的 `hostrun`、工具与共用 Skill 库 |
| `stop` | `docker compose stop`，数据保留；有多套时可以选一套或全部 |
| `update` | 在容器里运行 `box-update`，升级 Claude 桌面版、Claude Code 和 Chrome |
| `check` | 在容器里运行 `box-check` |
| `config` | 重新设置数据目录、宿主机共享目录及 `hostrun` 互通开关（可在此切回纯隔离模式）并重启 |
| `rebuild` | 更新镜像。Mac：给当前镜像打回滚标签 → 构建 → 停止桌面 → 把数据卷备份到 `~/goldcage-backups/` → 重建 → 自检，失败自动回滚，`--check` 只检查。Windows：拉取最新的底座镜像并重新构建 → 用新镜像重启 |

Mac 脚本都可以在终端里带实例名运行，例如 `mac/start.command work`；`rebuild` 还接受 `--check`。

**数据持久化**：除 `/config` 数据卷和挂载的宿主机目录外，容器里的改动在重建后都会丢失。数据卷设为 `external: true`，`docker compose down -v` 也删不掉它。

## 12. 一机多开

同一份 `compose.yaml` 可以起多套，每套是一个独立的 compose 项目：

| | 默认实例 | 其他实例（例如 `work`） |
|---|---|---|
| 配置 | 根目录 `.env`、`proxy/sing-box.json` | `instances/work/.env`、`instances/work/sing-box.json` |
| compose 项目名 | `goldcage` | `goldcage-work` |
| 端口 | `DESKTOP_PORT`，默认 3000 | 从 3100 起自动分配 |
| 数据卷 | `DATA_VOLUME`（旧安装为 `claudebox-home`） | `desktop-work_config` |
| 主机名、硬件身份、machine-id | 各自随机生成 | 各自随机生成 |

- 镜像是共用的，只构建一次。
- `instances/` 已被 `.gitignore` 排除。
- 每套的 sing-box 配置可以指向宿主机上不同的 SOCKS5 端口。
- DMI 覆盖层（`compose.override.yaml`）对所有实例一起生效。
- 如需自定义扩展（例如在 `net.ports` 下向 `127.0.0.1` 额外映射本地工具端口），可创建 `compose.custom.yaml`（或针对单套实例创建 `instances/<名字>/compose.custom.yaml`，参考 `compose.custom.yaml.example`），启动脚本会自动叠加加载，不会被 `compose.override.yaml` 覆盖。容器内通过 `docker exec` 或自定义服务调用 Claude Code 时，应通过 `/usr/local/bin/box-claude` 启动以执行与 `startwm.sh` 一致的环境变量清洗。
- 命令行操作某一套时，带上项目名和 env 文件：`docker compose -p goldcage-work --env-file instances/work/.env up -d`。
