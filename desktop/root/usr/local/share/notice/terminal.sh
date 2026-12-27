# 署名声明：只在交互式终端里显示（Claude Code 等执行命令用的非交互 shell 不显示）
case "$-" in *i*) ;; *) return 0 2>/dev/null || exit 0 ;; esac
[ -n "${_notice_shown:-}" ] && return 0
_notice_shown=1
printf '\033[38;5;179m%s\033[0m\n' "GoldCage 金丝笼 · 免费、源码公开 · 作者 jidouqie · X / Bilibili / 抖音 / YouTube / 公众号 全网同名「吉豆茄」 · github.com/jidouqie/goldcage"
