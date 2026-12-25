# GoldCage 桌面镜像：Debian + XFCE 桌面（Selkies 串流，浏览器访问）
# 预装：T3 Code、Claude 桌面版（官方 apt 源）、Google Chrome（arm64 无官方包时退回 Chromium）、
#       中文字体、fcitx5（已安装，默认不启动）、gnome-keyring（保存 Claude 登录状态）、ssh 客户端、keysync 输入法模块
ARG BASE_IMAGE=lscr.io/linuxserver/webtop:debian-xfce

# --- 编译 keysync GTK 输入法模块（防丢字，原理见 keysync/im-keysync.c 开头注释）---
# 用同一个底座编译，保证和运行时的 GTK 版本一致；编译工具只留在这一阶段，不进最终镜像
# 构建缓存键：e4lpDJndLrgPtYbLi6bYfkdo
FROM ${BASE_IMAGE} AS keysync
RUN set -eux; \
    retry() { n=0; until "$@"; do n=$((n+1)); [ "$n" -ge 3 ] && return 1; sleep 2; done; }; \
    retry apt-get update; \
    retry env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gcc libc6-dev pkg-config libgtk-3-dev
COPY keysync/im-keysync.c /src/
RUN gcc -shared -fPIC -O2 -Wall -Werror -o /src/im-keysync.so /src/im-keysync.c \
        $(pkg-config --cflags --libs gtk+-3.0 x11)

FROM ${BASE_IMAGE}

LABEL org.opencontainers.image.title="GoldCage" \
      org.opencontainers.image.description="GoldCage Debian XFCE desktop with T3 Code" \
      org.opencontainers.image.authors="jidouqie" \
      org.opencontainers.image.source="https://github.com/jidouqie/goldcage" \
      org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0"

ARG CLAUDE_KEY_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE

ENV TZ=America/Los_Angeles \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    GTK_IM_MODULE=keysync

RUN set -eux; \
    printf 'Acquire::Retries "5";\nAcquire::http::Pipeline-Depth "0";\n' > /etc/apt/apt.conf.d/80retries; \
    retry() { n=0; until "$@"; do n=$((n+1)); [ "$n" -ge 3 ] && return 1; sleep 2; done; }; \
    retry apt-get update; \
    retry env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        tzdata locales \
        ca-certificates curl gnupg sudo openssh-client jq procps iproute2 \
        fonts-noto-cjk fonts-noto-color-emoji \
        fcitx5 fcitx5-chinese-addons fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
        fcitx5-frontend-qt5 fcitx5-config-qt im-config \
        gnome-keyring libsecret-1-0 libsecret-tools dbus-x11 xfce4-terminal; \
    \
    # --- 固定时区、地区与语言为美国洛杉矶 (America/Los_Angeles / en_US.UTF-8) ---
    ln -snf /usr/share/zoneinfo/America/Los_Angeles /etc/localtime; \
    echo "America/Los_Angeles" > /etc/timezone; \
    sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen; \
    locale-gen en_US.UTF-8; \
    update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 LANGUAGE=en_US:en

RUN set -eux; \
    retry() { n=0; until "$@"; do n=$((n+1)); [ "$n" -ge 3 ] && return 1; sleep 2; done; }; \
    # --- Claude 桌面版官方 apt 源（校验签名指纹）---
    retry curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc \
        https://downloads.claude.ai/claude-desktop/key.asc; \
    gpg --show-keys --with-colons /usr/share/keyrings/claude-desktop-archive-keyring.asc \
        | grep -q "fpr:::::::::${CLAUDE_KEY_FPR}:"; \
    echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
        > /etc/apt/sources.list.d/claude-desktop.list; \
    \
    # --- Google Chrome 官方 apt 源 ---
    retry curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
        | gpg --dearmor -o /usr/share/keyrings/google-chrome.gpg; \
    echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
        > /etc/apt/sources.list.d/google-chrome.list; \
    \
    retry apt-get update; \
    # 不装推荐包：Cowork 需要的 QEMU/KVM 在容器里用不了
    retry env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends claude-desktop; \
    retry env DEBIAN_FRONTEND=noninteractive apt-get install -y google-chrome-stable \
        || retry env DEBIAN_FRONTEND=noninteractive apt-get install -y chromium; \
    \
    # 固定、与真机无关的 machine-id
    echo "c1a0deb0c1a0deb0c1a0deb0c1a0deb0" > /etc/machine-id; \
    mkdir -p /var/lib/dbus; cp /etc/machine-id /var/lib/dbus/machine-id; \
    \
    apt-get clean; rm -rf /var/lib/apt/lists/*

# Pin the official T3 Code Debian package by version and architecture.
ARG T3_CODE_VERSION=0.1.17
ARG T3_CODE_SHA256_AMD64=d6aedf0ced4587e54fe2742e71de649cad8388d94be1e6ac663a8798ef797507
ARG T3_CODE_SHA256_ARM64=3c8d452343c61ab76dd945f123b1ee519c2875d4bbd309be1a61048bde4ecded
RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
        amd64) digest="$T3_CODE_SHA256_AMD64" ;; \
        arm64) digest="$T3_CODE_SHA256_ARM64" ;; \
        *) echo "Unsupported T3 Code architecture: $arch" >&2; exit 1 ;; \
    esac; \
    pkg="/tmp/t3code.deb"; \
    curl --retry 5 --retry-all-errors --connect-timeout 15 --proto '=https' -fsSL \
        "https://github.com/pingdotgg/t3code/releases/download/v${T3_CODE_VERSION}/T3-Code-${T3_CODE_VERSION}-${arch}.deb" -o "$pkg"; \
    printf '%s  %s\n' "$digest" "$pkg" | sha256sum -c -; \
    test "$(dpkg-deb -f "$pkg" Package)" = t3code; \
    test "$(dpkg-deb -f "$pkg" Architecture)" = "$arch"; \
    test "$(dpkg-deb -f "$pkg" Version)" = "$T3_CODE_VERSION"; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$pkg"; \
    rm -f "$pkg"; \
    apt-get clean; rm -rf /var/lib/apt/lists/*; \
    test -x /usr/bin/t3code; \
    sed -i 's|^Exec=.*|Exec=/usr/bin/t3code --no-sandbox %U|' /usr/share/applications/t3code.desktop

# keysync 输入法模块：装进 GTK 3 模块目录并登记；ENV GTK_IM_MODULE=keysync 让所有 GTK 程序
# （Chrome、Claude 桌面版、终端）使用它。它不是中文输入法，也不起任何进程。
COPY --from=keysync /src/im-keysync.so /tmp/im-keysync.so
RUN set -eux; \
    dir="$(ls -d /usr/lib/*/gtk-3.0/3.0.0/immodules | head -n1)"; \
    install -m 644 /tmp/im-keysync.so "$dir/im-keysync.so"; rm -f /tmp/im-keysync.so; \
    "$(ls /usr/lib/*/libgtk-3-0*/gtk-query-immodules-3.0 | head -n1)" --update-cache; \
    grep -q '"keysync"' "$dir/../immodules.cache"

# 桌面会话入口：底座原来的 startwm.sh 改名保留，由本仓库的 startwm.sh 先清理环境变量再调用它
RUN test -f /defaults/startwm.sh && mv /defaults/startwm.sh /defaults/startwm.base.sh

COPY root/ /
RUN find /custom-cont-init.d /usr/local/bin /defaults/startwm.sh -type f \
        -exec sed -i 's/\r$//' {} + -exec chmod 755 {} +

# Keep fixed pixel density for the Selkies client when moving between displays.
RUN set -eux; \
    cp -a /usr/share/selkies/web /usr/share/selkies/web-fixed; \
    perl -0pi -e 'BEGIN { local $/; open my $f, "<", "/usr/local/share/desktop/dpr-snippet.html" or die; $s = <$f> } s#<head>#<head>$s#' \
        /usr/share/selkies/web-fixed/index.html; \
    grep -q '/\*dpr\*/' /usr/share/selkies/web-fixed/index.html
