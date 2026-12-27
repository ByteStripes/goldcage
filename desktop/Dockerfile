# GoldCage 桌面镜像：Debian + XFCE 桌面（Selkies 串流，浏览器访问）
# 预装：Claude 桌面版（官方 apt 源）、Google Chrome（arm64 无官方包时退回 Chromium）、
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
      org.opencontainers.image.description="GoldCage 金丝笼：免费、源码公开的 Claude 隔离桌面方案。作者 jidouqie，X / Bilibili / 抖音 / YouTube / 公众号 全网同名「吉豆茄」。" \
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
RUN find /custom-cont-init.d /usr/local/bin /defaults/startwm.sh /opt/claude-vm-hostrun/scripts -type f \
        -exec sed -i 's/\r$//' {} + -exec chmod 755 {} + && \
    chmod 644 /usr/local/lib/*.sh && \
    for loc in en_US.UTF-8 en_GB.UTF-8 en_SG.UTF-8 en_AU.UTF-8 en_CA.UTF-8 en_HK.UTF-8 en_IE.UTF-8 en_NZ.UTF-8; do \
        sed -i -E "s/^# *(${loc} UTF-8)/\1/" /etc/locale.gen; \
    done && \
    locale-gen

# 网页客户端的两份副本（40-notice 启动时选用其中一份）：
# - web-fixed：在页面最前面固定像素密度，浏览器拖到不同显示器上时，远程桌面的分辨率和界面大小保持不变
# - web-notice：web-fixed 再加上顶部署名条（GoldCage · jidouqie · 抖音「吉豆茄」），作者模式之外使用
# 交互式终端的署名：bash.bashrc 读取 /etc/profile.d/zz-notice.sh（启用时才存在）
RUN set -eux; \
    cp -a /usr/share/selkies/web /usr/share/selkies/web-fixed; \
    perl -0pi -e 'BEGIN { local $/; open my $f, "<", "/usr/local/share/notice/dpr-snippet.html" or die; $s = <$f> } s#<head>#<head>$s#' \
        /usr/share/selkies/web-fixed/index.html; \
    grep -q '/\*dpr\*/' /usr/share/selkies/web-fixed/index.html; \
    cp -a /usr/share/selkies/web-fixed /usr/share/selkies/web-notice; \
    perl -0pi -e 'BEGIN { local $/; open my $f, "<", "/usr/local/share/notice/web-snippet.html" or die; $s = <$f> } s#</body>#$s</body>#' \
        /usr/share/selkies/web-notice/index.html; \
    grep -q gc-notice /usr/share/selkies/web-notice/index.html; \
    printf '\n[ -r /etc/profile.d/zz-notice.sh ] && . /etc/profile.d/zz-notice.sh\n' >> /etc/bash.bashrc

# 构建阶段同步默认地区/时区（宿主机脚本首次构建时已按代理出口 IP 探测传入；运行期多开不同地区时由 05-locale-proxy 动态覆盖）
ARG BOX_COUNTRY=auto
ARG BOX_TZ=auto
ARG BOX_LANG=auto
RUN . /usr/local/lib/region.sh && \
    region_compute_profile "${BOX_COUNTRY}" "${BOX_TZ}" "${BOX_LANG}" && \
    region_apply_system

LABEL org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0 AND LicenseRef-GoldCage-No-AI-Training-1.0"
