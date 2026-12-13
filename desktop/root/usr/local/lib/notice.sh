# 署名声明的显示开关（被 40-notice、box-check、box-update 引用）。
# GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」），禁止商用；花钱买到的请退款。
# 作者自用：env 文件里 LICENSE_KEY 的 SHA-256 等于下面的值时不显示署名。其他人请保留署名。
NOTICE_OWNER_SHA256=2f1792f6f93acdbae1c68d219296b179a6f3851d2bb3b49c6e14f055606a66d7
notice_hidden() {
  local k="${LICENSE_KEY:-$(cat /run/s6/container_environment/LICENSE_KEY 2>/dev/null)}"
  [ -n "$k" ] && [ "$(printf %s "$k" | sha256sum | cut -d' ' -f1)" = "$NOTICE_OWNER_SHA256" ]
}
notice_print() { echo; cat /usr/local/share/notice/notice.txt; }
