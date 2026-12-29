#!/bin/bash
# 根据代理出口 IP 所在国家与时区，统一计算并同步容器全链路地区/时区/浏览器配置。
# 原则：界面与网页语言始终保持纯英文（避免切成德语/日语等小众或非预期语言），
#       时区（TZ / /etc/timezone）与地区格式（en_US / en_GB / en_SG / en_AU / en_CA 等）严格跟随出口 IP。

EXT_ID="fcoeoabgfenejglbffodgkkbkcdhcgfn"

# 判断国家/地区代码是否属于 Claude 官方不支持地区（参见 anthropic.com/supported-countries）
region_is_claude_unsupported() {
  local cc
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  case "$cc" in
    CN|HK|MO|RU|BY|IR|KP|CU|SY|VE|MM|AF|SD|SS|SO|LY|YE|ER|CF|CD|ML|NI) return 0 ;;
    *) return 1 ;;
  esac
}

region_country_cn_name() {
  local cc
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  case "$cc" in
    CN) printf '中国大陆' ;;
    HK) printf '中国香港' ;;
    MO) printf '中国澳门' ;;
    RU) printf '俄罗斯' ;;
    BY) printf '白俄罗斯' ;;
    IR) printf '伊朗' ;;
    KP) printf '朝鲜' ;;
    CU) printf '古巴' ;;
    SY) printf '叙利亚' ;;
    VE) printf '委内瑞拉' ;;
    MM) printf '缅甸' ;;
    AF) printf '阿富汗' ;;
    *)  printf '%s' "$cc" ;;
  esac
}

# 判断时区是否为合法的「具体城市级」IANA 时区（Continent/City），排除 UTC / GMT / Etc/* 等笼统值
region_is_valid_city_tz() {
  local tz="${1:-}"
  [ -n "$tz" ] || return 1
  case "$tz" in
    UTC|GMT*|Universal|Zulu|Factory|localtime|Etc/*|SystemV/*) return 1 ;;
    */*) ;;
    *) return 1 ;;
  esac
  if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
    return 1
  fi
  return 0
}

# 针对跨时区大国（美/加/澳/巴/墨等），当接口返回了州/省或城市但时区缺失/笼统时，按州省与城市反推精确城市时区
region_tz_from_subdivision() {
  local cc reg city key
  cc="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  reg="$(printf '%s' "${2:-}" | tr '[:upper:]' '[:lower:]')"
  city="$(printf '%s' "${3:-}" | tr '[:upper:]' '[:lower:]')"
  key="${city},${reg}"
  case "$cc" in
    US)
      case "$key" in
        *honolulu*|*hawaii*) printf 'Pacific/Honolulu'; return 0 ;;
        *anchorage*|*fairbanks*|*juneau*|*alaska*) printf 'America/Anchorage'; return 0 ;;
        *phoenix*|*tucson*|*scottsdale*|*mesa*|*arizona*) printf 'America/Phoenix'; return 0 ;;
        *denver*|*boulder*|*colorado*|*salt\ lake*|*utah*|*albuquerque*|*new\ mexico*|*boise*|*idaho*|*montana*|*wyoming*) printf 'America/Denver'; return 0 ;;
        *chicago*|*illinois*|*dallas*|*richardson*|*plano*|*houston*|*austin*|*san\ antonio*|*texas*|*minneapolis*|*minnesota*|*st.\ louis*|*kansas\ city*|*missouri*|*new\ orleans*|*louisiana*|*milwaukee*|*wisconsin*|*nashville*|*memphis*|*tennessee*|*oklahoma*|*iowa*|*arkansas*|*alabama*|*mississippi*|*nebraska*) printf 'America/Chicago'; return 0 ;;
        *indianapolis*|*indiana*) printf 'America/Indiana/Indianapolis'; return 0 ;;
        *detroit*|*michigan*) printf 'America/Detroit'; return 0 ;;
        *new\ york*|*manhattan*|*brooklyn*|*buffalo*|*new\ jersey*|*newark*|*clifton*|*secaucus*|*piscataway*|*ashburn*|*reston*|*virginia*|*miami*|*orlando*|*tampa*|*jacksonville*|*florida*|*atlanta*|*georgia*|*boston*|*massachusetts*|*philadelphia*|*pittsburgh*|*pennsylvania*|*washington,\ d*|*district\ of\ columbia*|*charlotte*|*raleigh*|*north\ carolina*|*south\ carolina*|*columbus*|*cleveland*|*ohio*|*baltimore*|*maryland*|*connecticut*|*delaware*|*maine*|*new\ hampshire*|*rhode\ island*|*vermont*|*west\ virginia*) printf 'America/New_York'; return 0 ;;
        *los\ angeles*|*san\ jose*|*san\ francisco*|*fremont*|*santa\ clara*|*sunnyvale*|*mountain\ view*|*palo\ alto*|*san\ diego*|*sacramento*|*irvine*|*california*|*seattle*|*spokane*|*washington*|*portland*|*hillsboro*|*oregon*|*las\ vegas*|*reno*|*nevada*) printf 'America/Los_Angeles'; return 0 ;;
      esac ;;
    CA)
      case "$key" in
        *vancouver*|*victoria*|*british\ columbia*) printf 'America/Vancouver'; return 0 ;;
        *calgary*|*edmonton*|*alberta*) printf 'America/Edmonton'; return 0 ;;
        *regina*|*saskatoon*|*saskatchewan*) printf 'America/Regina'; return 0 ;;
        *winnipeg*|*manitoba*) printf 'America/Winnipeg'; return 0 ;;
        *halifax*|*nova\ scotia*|*new\ brunswick*|*prince\ edward*) printf 'America/Halifax'; return 0 ;;
        *st.\ john*|*newfoundland*) printf 'America/St_Johns'; return 0 ;;
        *toronto*|*ottawa*|*ontario*|*montreal*|*quebec*) printf 'America/Toronto'; return 0 ;;
      esac ;;
    AU)
      case "$key" in
        *perth*|*western\ australia*) printf 'Australia/Perth'; return 0 ;;
        *brisbane*|*gold\ coast*|*queensland*) printf 'Australia/Brisbane'; return 0 ;;
        *adelaide*|*south\ australia*) printf 'Australia/Adelaide'; return 0 ;;
        *darwin*|*northern\ territory*) printf 'Australia/Darwin'; return 0 ;;
        *hobart*|*tasmania*) printf 'Australia/Hobart'; return 0 ;;
        *melbourne*|*victoria*) printf 'Australia/Melbourne'; return 0 ;;
        *sydney*|*new\ south\ wales*|*canberra*|*capital\ territory*) printf 'Australia/Sydney'; return 0 ;;
      esac ;;
  esac
  return 1
}

region_clean_label() {
  printf '%s' "${1:-}" | tr -d '"'\''`\\$|;#\r\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

region_format_city_label() {
  local city reg
  city="$(region_clean_label "${1:-}")"
  reg="$(region_clean_label "${2:-}")"
  if [ -n "$city" ] && [ -n "$reg" ] && [ "$city" != "$reg" ]; then
    printf '%s, %s' "$city" "$reg"
  elif [ -n "$city" ]; then
    printf '%s' "$city"
  else
    printf '%s' "$reg"
  fi
}

# 通过当前网络出口并发查询 3 个独立 GeoIP 源，做「城市级优先 + 多源多数投票」匹配，
# 确保精确落到 IP 实际所在的【具体城市 -> 该城市所属 IANA 时区】，绝不按国家笼统一刀切。
# 输出：IP|COUNTRY|TZ|CITY_LABEL
region_detect_geoip() {
  local tmpdir f1 f2 f3 i raw ip cc tz city reg loc has_city best_idx=0 best_votes=0 votes j
  tmpdir="$(mktemp -d 2>/dev/null || echo "/tmp/gc-geo-$$")"
  mkdir -p "$tmpdir"
  f1="$tmpdir/1"; f2="$tmpdir/2"; f3="$tmpdir/3"

  ( curl -fsSL -m 5 https://ipinfo.io/json >"$f1" 2>/dev/null || true ) &
  ( curl -fsSL -m 5 https://ipwho.is/ >"$f2" 2>/dev/null || true ) &
  ( curl -fsSL -m 5 https://get.geojs.io/v1/ip/geo.json >"$f3" 2>/dev/null || true ) &
  wait

  local -a c_ip c_cc c_tz c_loc c_city
  local n=0

  for i in 1 2 3; do
    ip=""; cc=""; tz=""; city=""; reg=""
    raw="$(cat "$tmpdir/$i" 2>/dev/null || true)"
    [ -n "$raw" ] || continue
    case "$i" in
      1)
        ip="$(printf '%s' "$raw" | jq -r '.ip // empty' 2>/dev/null || true)"
        cc="$(printf '%s' "$raw" | jq -r '.country // empty' 2>/dev/null || true)"
        tz="$(printf '%s' "$raw" | jq -r '.timezone // empty' 2>/dev/null || true)"
        city="$(printf '%s' "$raw" | jq -r '.city // empty' 2>/dev/null || true)"
        reg="$(printf '%s' "$raw" | jq -r '.region // empty' 2>/dev/null || true)" ;;
      2)
        ip="$(printf '%s' "$raw" | jq -r 'select(.success == true) | .ip // empty' 2>/dev/null || true)"
        cc="$(printf '%s' "$raw" | jq -r 'select(.success == true) | .country_code // empty' 2>/dev/null || true)"
        tz="$(printf '%s' "$raw" | jq -r 'select(.success == true) | .timezone.id // empty' 2>/dev/null || true)"
        city="$(printf '%s' "$raw" | jq -r 'select(.success == true) | .city // empty' 2>/dev/null || true)"
        reg="$(printf '%s' "$raw" | jq -r 'select(.success == true) | .region // empty' 2>/dev/null || true)" ;;
      3)
        ip="$(printf '%s' "$raw" | jq -r '.ip // empty' 2>/dev/null || true)"
        cc="$(printf '%s' "$raw" | jq -r '.country_code // empty' 2>/dev/null || true)"
        tz="$(printf '%s' "$raw" | jq -r '.timezone // empty' 2>/dev/null || true)"
        city="$(printf '%s' "$raw" | jq -r '.city // empty' 2>/dev/null || true)"
        reg="$(printf '%s' "$raw" | jq -r '.region // empty' 2>/dev/null || true)" ;;
    esac
    cc="$(printf '%s' "$cc" | tr '[:lower:]' '[:upper:]')"
    [ "$cc" = "UK" ] && cc="GB"
    [[ "$cc" =~ ^[A-Z]{2}$ ]] || continue
    [ -n "$ip" ] || continue

    if ! region_is_valid_city_tz "$tz"; then
      tz="$(region_tz_from_subdivision "$cc" "$reg" "$city" || true)"
    fi
    region_is_valid_city_tz "$tz" || continue

    loc="$(region_format_city_label "$city" "$reg")"
    has_city=0
    [ -n "$city" ] && has_city=1

    n=$((n + 1))
    c_ip[$n]="$ip"
    c_cc[$n]="$cc"
    c_tz[$n]="$tz"
    c_loc[$n]="$loc"
    c_city[$n]="$has_city"
  done
  rm -rf "$tmpdir"

  [ "$n" -gt 0 ] || return 1

  # 第一优先级：解析出了具体城市（has_city=1）的候选里，按 (国家+城市时区) 多数投票选出共识结果（若票数相同取优先级最高的源）
  for ((i = 1; i <= n; i++)); do
    [ "${c_city[$i]}" = "1" ] || continue
    votes=0
    for ((j = 1; j <= n; j++)); do
      if [ "${c_cc[$j]}" = "${c_cc[$i]}" ] && [ "${c_tz[$j]}" = "${c_tz[$i]}" ]; then
        votes=$((votes + 1))
      fi
    done
    if [ "$votes" -gt "$best_votes" ]; then
      best_votes="$votes"
      best_idx="$i"
    fi
  done

  # 第二优先级：极端情况下 3 个库均未返回城市名时，在合法城市级 IANA 时区里按多数投票选择
  if [ "$best_idx" -eq 0 ]; then
    for ((i = 1; i <= n; i++)); do
      votes=0
      for ((j = 1; j <= n; j++)); do
        if [ "${c_cc[$j]}" = "${c_cc[$i]}" ] && [ "${c_tz[$j]}" = "${c_tz[$i]}" ]; then
          votes=$((votes + 1))
        fi
      done
      if [ "$votes" -gt "$best_votes" ]; then
        best_votes="$votes"
        best_idx="$i"
      fi
    done
  fi

  [ "$best_idx" -gt 0 ] || return 1
  printf '%s|%s|%s|%s\n' "${c_ip[$best_idx]}" "${c_cc[$best_idx]}" "${c_tz[$best_idx]}" "${c_loc[$best_idx]}"
  return 0
}

region_country_from_tz() {
  local tz="${1:-}" cc=""
  [ -z "$tz" ] && return 1
  if [ -r /usr/share/zoneinfo/zone.tab ]; then
    cc="$(awk -v t="$tz" '$1 !~ /^#/ && $3 == t { print $1; exit }' /usr/share/zoneinfo/zone.tab)"
  fi
  if [ -z "$cc" ] && [ -r /usr/share/zoneinfo/zone1970.tab ]; then
    cc="$(awk -v t="$tz" '$1 !~ /^#/ && $3 == t { split($1, a, ","); print a[1]; exit }' /usr/share/zoneinfo/zone1970.tab)"
  fi
  [ -n "$cc" ] && printf '%s' "$cc"
}

region_default_tz_for_country() {
  local cc="${1:-}" tz=""
  case "$cc" in
    US) printf 'America/Los_Angeles'; return 0 ;;
    GB|UK) printf 'Europe/London'; return 0 ;;
    SG) printf 'Asia/Singapore'; return 0 ;;
    AT) printf 'Europe/Vienna'; return 0 ;;
    DE) printf 'Europe/Berlin'; return 0 ;;
    FR) printf 'Europe/Paris'; return 0 ;;
    NL) printf 'Europe/Amsterdam'; return 0 ;;
    CH) printf 'Europe/Zurich'; return 0 ;;
    IE) printf 'Europe/Dublin'; return 0 ;;
    AU) printf 'Australia/Sydney'; return 0 ;;
    NZ) printf 'Pacific/Auckland'; return 0 ;;
    CA) printf 'America/Toronto'; return 0 ;;
    HK) printf 'Asia/Hong_Kong'; return 0 ;;
    TW) printf 'Asia/Taipei'; return 0 ;;
    JP) printf 'Asia/Tokyo'; return 0 ;;
    KR) printf 'Asia/Seoul'; return 0 ;;
    IN) printf 'Asia/Kolkata'; return 0 ;;
    MY) printf 'Asia/Kuala_Lumpur'; return 0 ;;
  esac
  if [ -n "$cc" ] && [ -r /usr/share/zoneinfo/zone.tab ]; then
    tz="$(awk -v c="$cc" '$1 == c { print $3; exit }' /usr/share/zoneinfo/zone.tab)"
  fi
  printf '%s' "${tz:-America/Los_Angeles}"
}

# 输入：<country|auto> <tz|auto> [<explicit_lang|auto>]
# 输出全局变量：REG_COUNTRY / REG_TZ / REG_LANG / REG_LANGUAGE / REG_APP_LOCALE / REG_ACCEPT_LANGS / REG_FORCED_LANGS_JSON / REG_SPELLCHECK
region_compute_profile() {
  local cc="${1:-}" tz="${2:-}" want_lang="${3:-}" base
  [ "$cc" = "auto" ] && cc=""
  [ "$tz" = "auto" ] && tz=""
  [ "$want_lang" = "auto" ] && want_lang=""
  cc="$(printf '%s' "$cc" | tr '[:lower:]' '[:upper:]')"
  [ "$cc" = "UK" ] && cc="GB"

  if [ -n "$tz" ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
    tz=""
  fi
  if [ -z "$tz" ]; then
    tz="$(region_default_tz_for_country "$cc")"
  fi
  [ -f "/usr/share/zoneinfo/$tz" ] || tz="America/Los_Angeles"

  if [ -z "$cc" ]; then
    cc="$(region_country_from_tz "$tz" || true)"
  fi
  [[ "$cc" =~ ^[A-Z]{2}$ ]] || cc="US"

  # 语言固定保持英文（en_*.UTF-8）；仅在用户显式传入合法 en_*.UTF-8 时尊重，否则按国家/大洲匹配对应英文地区
  if [[ "$want_lang" =~ ^en_[A-Z]{2}\.UTF-8$ ]] && grep -q "^${want_lang} UTF-8$" /usr/share/i18n/SUPPORTED 2>/dev/null; then
    REG_LANG="$want_lang"
  elif grep -q "^en_${cc}\.UTF-8 UTF-8$" /usr/share/i18n/SUPPORTED 2>/dev/null; then
    REG_LANG="en_${cc}.UTF-8"
  else
    case "$tz" in
      Europe/*|Africa/*|Indian/*|Australia/*)
        REG_LANG="en_GB.UTF-8" ;;
      *)
        case "$cc" in
          AT|DE|FR|NL|CH|BE|LU|SE|NO|FI|IT|ES|PT|PL|CZ|HU|RO|GR|IN|MY|TH|ID|VN|AE|IL|TR)
            REG_LANG="en_GB.UTF-8" ;;
          *)
            REG_LANG="en_US.UTF-8" ;;
        esac ;;
    esac
  fi

  base="${REG_LANG%.UTF-8}"
  case "$base" in
    en_US) REG_LANGUAGE="en_US:en"; REG_APP_LOCALE="en-US" ;;
    en_GB) REG_LANGUAGE="en_GB:en"; REG_APP_LOCALE="en-GB" ;;
    en_CA|en_PH) REG_LANGUAGE="${base}:en_US:en"; REG_APP_LOCALE="en-US" ;;
    *) REG_LANGUAGE="${base}:en_GB:en"; REG_APP_LOCALE="en-GB" ;;
  esac

  # Chrome / Chromium 内置合法的 en-XX Accept-Language 标签
  case "$cc" in
    US)
      REG_ACCEPT_LANGS="en-US,en"
      REG_FORCED_LANGS_JSON='["en-US","en"]' ;;
    GB)
      REG_ACCEPT_LANGS="en-GB,en"
      REG_FORCED_LANGS_JSON='["en-GB","en"]' ;;
    SG|AU|IE|IN|MY|NZ|ZA|ZW)
      REG_ACCEPT_LANGS="en-${cc},en-GB,en"
      REG_FORCED_LANGS_JSON="[\"en-${cc}\",\"en-GB\",\"en\"]" ;;
    CA|PH)
      REG_ACCEPT_LANGS="en-${cc},en-US,en"
      REG_FORCED_LANGS_JSON="[\"en-${cc}\",\"en-US\",\"en\"]" ;;
    *)
      if [ "$REG_APP_LOCALE" = "en-GB" ]; then
        REG_ACCEPT_LANGS="en-GB,en-US,en"
        REG_FORCED_LANGS_JSON='["en-GB","en-US","en"]'
      else
        REG_ACCEPT_LANGS="en-US,en"
        REG_FORCED_LANGS_JSON='["en-US","en"]'
      fi ;;
  esac

  REG_COUNTRY="$cc"
  REG_TZ="$tz"
  REG_SPELLCHECK="$REG_APP_LOCALE"
}

region_ensure_locale() {
  local loc="${1:-en_US.UTF-8}" norm
  norm="$(printf '%s' "$loc" | tr '[:upper:]' '[:lower:]' | tr -d '-')"
  if locale -a 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr -d '-' | grep -qxF "$norm"; then
    return 0
  fi
  if [ -w /etc/locale.gen ] && grep -qE "^# *${loc} UTF-8" /etc/locale.gen 2>/dev/null; then
    sed -i -E "s/^# *(${loc} UTF-8)/\1/" /etc/locale.gen
    locale-gen "$loc" >/dev/null 2>&1 || locale-gen >/dev/null 2>&1 || true
  fi
}

region_build_chrome_policy() {
  local app_loc="${REG_APP_LOCALE:-en-US}"
  local forced="${REG_FORCED_LANGS_JSON:-[\"en-US\",\"en\"]}"
  local spell="${REG_SPELLCHECK:-en-US}"
  printf '{\n  "ApplicationLocaleValue": "%s",\n  "ForcedLanguages": %s,\n  "SpellcheckLanguage": ["%s"],\n  "SyncTypesListDisabled": ["preferences"],\n  "ExtensionInstallForcelist": ["%s;https://clients2.google.com/service/update2/crx"]\n}\n' \
    "$app_loc" "$forced" "$spell" "$EXT_ID"
}

region_apply_system() {
  region_ensure_locale "$REG_LANG"

  ln -snf "/usr/share/zoneinfo/${REG_TZ}" /etc/localtime
  rm -f /etc/timezone /etc/default/locale
  printf '%s\n' "$REG_TZ" > /etc/timezone
  cat > /etc/default/locale <<EOF
LANG=${REG_LANG}
LC_ALL=${REG_LANG}
LANGUAGE=${REG_LANGUAGE}
EOF
  chmod 444 /etc/timezone /etc/default/locale

  rm -f /etc/profile.d/99-claudebox-env.sh
  cat > /etc/profile.d/99-locale.sh <<EOF
export TZ="${REG_TZ}"
export LANG="${REG_LANG}"
export LC_ALL="${REG_LANG}"
export LANGUAGE="${REG_LANGUAGE}"
EOF
  chmod 644 /etc/profile.d/99-locale.sh

  cat > /etc/environment <<EOF
TZ="${REG_TZ}"
LANG="${REG_LANG}"
LC_ALL="${REG_LANG}"
LANGUAGE="${REG_LANGUAGE}"
EOF
  chmod 644 /etc/environment

  cat > /etc/default/locale-region <<EOF
REG_COUNTRY="${REG_COUNTRY}"
REG_CITY="$(region_clean_label "${REG_CITY:-}")"
REG_TZ="${REG_TZ}"
REG_LANG="${REG_LANG}"
REG_LANGUAGE="${REG_LANGUAGE}"
REG_APP_LOCALE="${REG_APP_LOCALE}"
REG_ACCEPT_LANGS="${REG_ACCEPT_LANGS}"
REG_FORCED_LANGS_JSON='${REG_FORCED_LANGS_JSON}'
REG_SPELLCHECK="${REG_SPELLCHECK}"
EOF
  chmod 644 /etc/default/locale-region

  # 同步 s6 容器运行时环境变量（注意不能带尾部换行符），使后续 init 脚本与桌面会话立即继承
  if [ -d /run/s6/container_environment ]; then
    printf '%s' "$REG_TZ"       > /run/s6/container_environment/TZ
    printf '%s' "$REG_LANG"     > /run/s6/container_environment/LANG
    printf '%s' "$REG_LANG"     > /run/s6/container_environment/LC_ALL
    printf '%s' "$REG_LANGUAGE" > /run/s6/container_environment/LANGUAGE
  fi

  local dir policy
  policy="$(region_build_chrome_policy)"
  for dir in /etc/opt/chrome/policies/managed /etc/chromium/policies/managed; do
    mkdir -p "$dir"
    rm -f "$dir/claudebox-extensions.json"
    printf '%s\n' "$policy" > "$dir/managed_policies.json"
  done
}

# The profile is on a user-writable volume. Read data without evaluating shell text.
region_read_saved() {
  local file="$1" key value
  [ -f "$file" ] && [ ! -L "$file" ] && [ -r "$file" ] || return 1
  while IFS='=' read -r key value; do
    value="$(printf '%s' "$value" | tr -d '"\r')"
    case "$key" in
      SAVED_COUNTRY) [[ "$value" =~ ^[A-Z]{2}$ ]] && SAVED_COUNTRY="$value" ;;
      SAVED_CITY) SAVED_CITY="$(region_clean_label "$value")" ;;
      SAVED_TZ) [[ "$value" =~ ^[A-Za-z0-9_+/-]+$ && -f "/usr/share/zoneinfo/$value" ]] && SAVED_TZ="$value" ;;
      SAVED_LANG) [[ "$value" =~ ^en_[A-Z]{2}\.UTF-8$ ]] && SAVED_LANG="$value" ;;
      SAVED_IP) [[ "$value" =~ ^[a-fA-F0-9.:]+$ ]] && SAVED_IP="$value" ;;
    esac
  done < "$file"
  return 0
}
