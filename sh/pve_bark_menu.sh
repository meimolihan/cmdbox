#!/bin/bash
set -uo pipefail

# ==== BOILERPLATE:START ====
# ====================== 终端配色（全脚本共用，勿改函数名/变量名） ======================
list_color_init() {
    export gl_hui=$'\033[38;5;59m'
    export gl_hong=$'\033[38;5;9m'
    export gl_lv=$'\033[38;5;10m'
    export gl_huang=$'\033[38;5;11m'
    export gl_lan=$'\033[38;5;32m'
    export gl_bai=$'\033[38;5;15m'
    export gl_zi=$'\033[38;5;13m'
    export gl_bufan=$'\033[38;5;14m'
    export reset=$'\033[0m'
}
list_color_init

# ====================== 日志函数（错误走 stderr） ======================
log_info()  { echo -e "${gl_lan}[信息]${gl_bai} $*"; }
log_ok()    { echo -e "${gl_lv}[成功]${gl_bai} $*"; }
log_warn()  { echo -e "${gl_huang}[警告]${gl_bai} $*"; }
log_error() { echo -e "${gl_hong}[错误]${gl_bai} $*" >&2; }

# ====================== 工具函数 ======================
sleep_fractional() {
    local seconds=$1
    if sleep "$seconds" 2>/dev/null; then return 0; fi
    if command -v perl >/dev/null 2>&1; then perl -e "select(undef, undef, undef, $seconds)"; return 0; fi
    if command -v python3 >/dev/null 2>&1; then python3 -c "import time; time.sleep($seconds)"; return 0; fi
    if command -v python >/dev/null 2>&1; then python -c "import time; time.sleep($seconds)"; return 0; fi
    local int_seconds=$(echo "$seconds" | awk '{print int($1+0.999)}')
    sleep "$int_seconds"
}

column_if_available() {
    if command -v column &> /dev/null; then
        column -t -s $'\t'
    else
        cat
    fi
}

break_end() {
    echo -e "${gl_lv}操作完成${gl_bai}"
    echo -e "${gl_bai}按任意键继续 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    read -r -n 1 -s -r -p ""
    echo ""
    clear
}

cancel_return() {
    local menu_name="${1:-上一级选单}"
    echo -ne "${gl_lv}即将返回到 ${gl_huang}${menu_name}${gl_lv} ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    sleep_fractional 0.6
    echo ""
    clear
}

exit_animation() {
    echo -ne "${gl_lv}即将退出 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}\c"
    sleep_fractional 0.5
    echo -ne "${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}\c"
    sleep_fractional 0.6
    echo ""
    clear
}

exit_script() {
    local frames=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
    local dots=(
        "${gl_hong}."
        "${gl_huang}."
        "${gl_lv}."
        "${gl_bufan}."
        "${gl_zi}."
    )
    local dot_buffer=""
    local frame_len=${#frames[@]}
    local dot_idx=0
    local total_dots=${#dots[@]}

    for ((i=0; i<20; i++)); do
        if (( i > 0 && i % 3 == 0 && dot_idx < total_dots )); then
            dot_buffer+=${dots[$dot_idx]}
            ((dot_idx++))
        fi
        echo -ne "\r\033[K${gl_bufan}${frames[i % frame_len]}${gl_bai} 正在退出 ${dot_buffer}"
        sleep_fractional 0.06
    done
    echo -e "\r\033[K${gl_lv}✓${gl_bai} 成功退出\n"
    clear
    exit 0
}

handle_invalid_input() {
    echo -ne "\r\033[K${gl_huang}无效的输入,请重新输入! ${gl_zi} 1 ${gl_huang} 秒后返回"
    sleep_fractional 1
    echo -ne "\r\033[K${gl_lv}无效的输入,请重新输入! ${gl_zi}0${gl_lv} 秒后返回"
    sleep_fractional 0.5
    echo -ne "\r\033[K"
    continue
}

handle_y_n() {
    echo -e "${gl_hong}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_hong}。${gl_bai}"
    sleep 1
    echo -e "${gl_huang}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_huang}。${gl_bai}"
    sleep 1
    echo -e "${gl_lv}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_lv}。${gl_bai}"
    sleep 0.5
    return 2
}

docker_compose_run() {
    local yml_file="$1"; shift
    local out ret
    if command -v docker-compose &>/dev/null; then
        out=$(docker-compose -f "$yml_file" "$@" 2>&1); ret=$?
    elif docker compose version &>/dev/null 2>&1; then
        out=$(docker compose -f "$yml_file" "$@" 2>&1); ret=$?
    else
        log_error "未找到 docker-compose / docker compose 命令"
        return 1
    fi
    [[ -n "$out" ]] && echo "$out"
    return $ret
}
# ==== BOILERPLATE:END ====

# ====================== 配置 ======================
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark.env}"
BARK_SCRIPT_LOCAL="${BARK_SCRIPT_LOCAL:-/usr/local/bin/pve_bark_inst.sh}"

BARK_CRON_MARK="# cmdbox-pve-bark-status"
BARK_CRON_SCHEDULE_DEFAULT="${BARK_CRON_SCHEDULE_DEFAULT:-0 8 * * *}"
BARK_CRON_LOG="${BARK_CRON_LOG:-/var/log/pve_bark_inst.log}"

sep_line() {
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
}

mask_secret() {
    local val="${1:-}"
    local len=${#val}
    if [[ -z "$val" ]]; then
        echo "(未设置)"
        return 0
    fi
    if (( len <= 8 )); then
        echo "****"
        return 0
    fi
    printf '%s****%s\n' "${val:0:4}" "${val: -4}"
}

load_bark_env() {
    BARK_SERVER=""
    BARK_KEY=""
    BARK_ICON=""
    COMPOSE_DIR=""

    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    if [[ -f "$env_file" ]]; then
        if bash -n "$env_file" 2>/dev/null; then
            # shellcheck disable=SC1090
            source "$env_file"
        else
            log_warn "配置文件语法错误: $env_file"
        fi
    fi
}

show_status() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    load_bark_env

    local cfg_state server_show key_show icon_show script_show running_count
    if [[ -f "$env_file" ]]; then
        cfg_state="${gl_lv}已存在${gl_bai}"
    else
        cfg_state="${gl_hong}不存在${gl_bai}"
    fi

    if [[ -f "$BARK_SCRIPT_LOCAL" ]]; then
        script_show="${gl_lv}已安装${gl_bai} (${BARK_SCRIPT_LOCAL})"
    else
        script_show="${gl_huang}未安装${gl_bai} (${BARK_SCRIPT_LOCAL})"
    fi

    running_count=0
    if command -v qm >/dev/null 2>&1; then
        running_count=$(( running_count + $(qm list 2>/dev/null | tail -n +2 | grep -c . || true) ))
    fi
    if command -v pct >/dev/null 2>&1; then
        running_count=$(( running_count + $(pct list 2>/dev/null | tail -n +2 | grep -c . || true) ))
    fi

    server_show="${BARK_SERVER:-(未设置)}"
    key_show="$(mask_secret "${BARK_KEY:-}")"
    icon_show="${BARK_ICON:-(未设置)}"

    echo -e "${gl_zi}>>> 当前PVE Bark通知状态${gl_bai}"
    sep_line
    echo -e "${gl_bai}PVE 实例： ${gl_lv}${running_count}${gl_bai} 个"
    echo -e "${gl_bai}默认检查：${gl_huang}全部 VM/LXC 实例（可传参指定 ID）${gl_bai}"
    echo -e "${gl_bai}配置文件：${cfg_state} ${gl_hui}(${env_file})${gl_bai}"
    echo -e "${gl_bai}本地脚本：${script_show}"
    echo -e "${gl_bai}Bark服务： ${gl_lan}${server_show}${gl_bai}"
    echo -e "${gl_bai}设备Key：  ${gl_lan}${key_show}${gl_bai}"
    echo -e "${gl_bai}通知图标： ${gl_lan}${icon_show}${gl_bai}"
    sep_line
}

install_bark_notify() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 安装 PVE Bark 通知${gl_bai}"
    sep_line
    log_info "将创建本地脚本: ${BARK_SCRIPT_LOCAL}"
    log_info "配置文件路径: ${env_file}"
    echo

    if [[ -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本已存在: ${BARK_SCRIPT_LOCAL}"
        read -r -e -p "$(echo -e "${gl_huang}是否覆盖安装？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            log_info "已取消安装"
            sep_line
            break_end
            return 0
        fi
    fi

    mkdir -p "$(dirname "$BARK_SCRIPT_LOCAL")"
    cat > "$BARK_SCRIPT_LOCAL" <<'__CMDBOX_PVE_BARK_INST__'
#!/bin/bash
set -uo pipefail

BARK_SERVER_DEFAULT="${BARK_SERVER_DEFAULT:-https://api.day.app}"
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark.env}"
GROUP_NAME_DEFAULT="${GROUP_NAME_DEFAULT:-pve-status}"
PVE_NODE="${PVE_NODE:-$(hostname -s 2>/dev/null || hostname)}"

save_bark_env() {
    local dir old_umask existing_compose_dir=""

    if [[ -f "$BARK_ENV_FILE" ]]; then
        existing_compose_dir=$(
            set +u
            source "$BARK_ENV_FILE" 2>/dev/null
            printf '%s' "${COMPOSE_DIR:-}"
        )
    fi

    dir="$(dirname "$BARK_ENV_FILE")"
    mkdir -p "$dir"
    chmod 700 "$dir"
    old_umask=$(umask)
    umask 077
    {
        [[ -n "${BARK_SERVER:-}" ]] && printf 'BARK_SERVER=%q\n' "$BARK_SERVER"
        [[ -n "${BARK_KEY:-}" ]]    && printf 'BARK_KEY=%q\n'    "$BARK_KEY"
        printf 'BARK_ICON=%q\n' "${BARK_ICON:-}"
        [[ -n "$existing_compose_dir" ]] && printf 'COMPOSE_DIR=%q\n' "$existing_compose_dir"
    } > "$BARK_ENV_FILE"
    umask "$old_umask"
    chmod 600 "$BARK_ENV_FILE"
}

validate_bark_config() {
    if [[ -z "${BARK_KEY:-}" ]]; then
        echo "配置无效: BARK_KEY 为空"
        return 1
    fi
    if [[ "$BARK_KEY" =~ [[:space:]] ]]; then
        echo "配置无效: BARK_KEY 包含空白字符"
        return 1
    fi
    if [[ ! "${BARK_SERVER:-}" =~ ^https?:// ]]; then
        echo "配置无效: BARK_SERVER 必须以 http:// 或 https:// 开头 (当前: ${BARK_SERVER:-空})"
        return 1
    fi
    return 0
}

validate_bark_icon() {
    if [[ -z "${BARK_ICON:-}" ]]; then
        return 0
    fi
    if [[ ! "$BARK_ICON" =~ ^https?:// ]]; then
        echo "配置无效: BARK_ICON 必须以 http:// 或 https:// 开头 (当前: $BARK_ICON)"
        return 1
    fi
    return 0
}

interactive_bark_config() {
    local need_core="${1:-1}"
    echo
    echo "=================================================="
    echo "Bark 配置 ($BARK_ENV_FILE)"
    echo "=================================================="
    while true; do
        if [[ "$need_core" == 1 ]]; then
            read -rp "Bark 服务器地址 [${BARK_SERVER:-$BARK_SERVER_DEFAULT}]: " input_server
            BARK_SERVER="${input_server:-${BARK_SERVER:-$BARK_SERVER_DEFAULT}}"

            read -rsp "Bark 设备 Key (直接回车跳过推送): " input_key
            echo
            BARK_KEY="${input_key:-${BARK_KEY:-}}"

            if [[ -z "$BARK_KEY" ]]; then
                echo "未输入 Key，跳过 Bark 推送。"
                return 1
            fi
        fi

        read -rp "通知图标 URL [${BARK_ICON:-无}] (直接回车忽略): " input_icon
        BARK_ICON="$input_icon"

        local ok=1
        if [[ "$need_core" == 1 ]] && ! validate_bark_config; then
            ok=0
        fi
        if ! validate_bark_icon; then
            ok=0
        fi

        if [[ $ok -eq 1 ]]; then
            save_bark_env
            echo "配置已保存到 $BARK_ENV_FILE (权限 600)"
            return 0
        fi
        echo "配置无效，请重新输入。"
        echo
    done
}

pve_list_all_guests() {
    PVE_GUEST_IDS=""
    local line vmid
    if command -v qm >/dev/null 2>&1; then
        while read -r line; do
            [[ "$line" =~ ^[[:space:]]*[0-9]+[[:space:]] ]] || continue
            vmid=$(awk '{print $1}' <<< "$line")
            PVE_GUEST_IDS+="VM:${vmid}"$'\n'
        done < <(qm list 2>/dev/null | tail -n +2)
    fi
    if command -v pct >/dev/null 2>&1; then
        while read -r line; do
            [[ "$line" =~ ^[[:space:]]*[0-9]+[[:space:]] ]] || continue
            vmid=$(awk '{print $1}' <<< "$line")
            PVE_GUEST_IDS+="CT:${vmid}"$'\n'
        done < <(pct list 2>/dev/null | tail -n +2)
    fi
}

pve_guest_status() {
    local guest_ref="$1"
    local kind="${guest_ref%%:*}"
    local vmid="${guest_ref#*:}"
    local status_raw=""

    if [[ "$kind" == "VM" ]]; then
        GUEST_TYPE="QM 虚拟机"
        GUEST_ENDPOINT="qemu"
        status_raw=$(qm status "$vmid" 2>/dev/null | awk '{print $2}')
        GUEST_NAME=$(qm config "$vmid" 2>/dev/null | awk -F': ' '$1=="name"{print $2; exit}')
    elif [[ "$kind" == "CT" ]]; then
        GUEST_TYPE="LXC 容器"
        GUEST_ENDPOINT="lxc"
        status_raw=$(pct status "$vmid" 2>/dev/null | awk '{print $2}')
        GUEST_NAME=$(pct config "$vmid" 2>/dev/null | awk -F': ' '$1=="hostname"{print $2; exit}')
    else
        return 1
    fi

    [[ -z "$status_raw" ]] && return 1
    GUEST_STATUS="$status_raw"
    GUEST_NAME="${GUEST_NAME:-未命名}"
    return 0
}

pve_find_guest_type() {
    local vmid="$1"
    if qm status "$vmid" >/dev/null 2>&1; then
        printf 'VM'
        return 0
    fi
    if pct status "$vmid" >/dev/null 2>&1; then
        printf 'CT'
        return 0
    fi
    return 1
}

pve_guest_metrics() {
    GUEST_METRICS=""
    if ! command -v pvesh >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
        return 0
    fi
    GUEST_METRICS=$(pvesh get "/nodes/${PVE_NODE}/${GUEST_ENDPOINT}/${GUEST_VMID}/status/current" --output-format=json 2>/dev/null | python3 -c '
import sys, json
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
def fmt(n):
    try:
        v = float(n)
    except (TypeError, ValueError):
        return "-"
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if v < 1024 or unit == "TiB":
            return ("%.0f%s" if unit == "B" else "%.1f%s") % (v, unit)
        v /= 1024
    return "-"
try:
    cpu = "%.2f%%" % (float(d.get("cpu", 0)) * 100)
except (TypeError, ValueError):
    cpu = "-"
print("|".join([
    cpu,
    "%s / %s" % (fmt(d.get("mem")), fmt(d.get("maxmem"))),
    "%s / %s" % (fmt(d.get("netin")), fmt(d.get("netout"))),
    "%s / %s" % (fmt(d.get("diskread")), fmt(d.get("diskwrite"))),
]))
' 2>/dev/null || true)
}

check_pve_guest_status() {
    local BARK_ENV_FILE="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    local report_file="/tmp/pve-guest-status-report-$$.txt"
    local group_name="$GROUP_NAME_DEFAULT"

    local _env_bark_server="${BARK_SERVER:-}"
    local _env_bark_key="${BARK_KEY:-}"
    local _env_bark_icon="${BARK_ICON:-}"

    local BARK_KEY="" BARK_SERVER="$BARK_SERVER_DEFAULT" BARK_ICON=""
    local CONFIG_VALID=0 ICON_KEY_PRESENT=0 PUSH_ENABLED=0

    if [[ -f "$BARK_ENV_FILE" ]]; then
        grep -q '^BARK_ICON=' "$BARK_ENV_FILE" && ICON_KEY_PRESENT=1
        if bash -n "$BARK_ENV_FILE" 2>/dev/null; then
            set -a
            source "$BARK_ENV_FILE"
            set +a
        else
            echo "警告: $BARK_ENV_FILE 语法错误，已忽略" >&2
        fi
    else
        echo "提示: 配置文件不存在: $BARK_ENV_FILE"
    fi

    [[ -n "$_env_bark_server" ]] && BARK_SERVER="$_env_bark_server"
    [[ -n "$_env_bark_key" ]] && BARK_KEY="$_env_bark_key"
    [[ -n "$_env_bark_icon" ]] && BARK_ICON="$_env_bark_icon"

    local _src=""
    if [[ -n "$_env_bark_key" ]]; then
        _src="环境变量"
    elif [[ -f "$BARK_ENV_FILE" && -n "$BARK_KEY" ]]; then
        _src="$BARK_ENV_FILE"
    fi
    [[ -n "$_src" ]] && echo "Bark 配置来源: $_src"

    if validate_bark_config; then
        CONFIG_VALID=1
        echo "Bark 配置有效"
    else
        echo "Bark 配置无效，需要配置"
    fi

    if [[ $CONFIG_VALID -eq 1 ]]; then
        if ! validate_bark_icon; then
            if [[ -t 0 ]]; then
                interactive_bark_config 0
            else
                BARK_ICON=""
            fi
        elif [[ $ICON_KEY_PRESENT -eq 0 && -z "$_env_bark_icon" && -t 0 ]]; then
            echo "检测到配置文件缺少通知图标设置，进入补充配置 (可直接回车忽略)。"
            interactive_bark_config 0
        fi
        PUSH_ENABLED=1
    else
        if [[ -t 0 ]]; then
            if interactive_bark_config 1; then
                PUSH_ENABLED=1
            fi
        else
            echo "非交互环境且 Bark 配置无效，将跳过推送。" >&2
        fi
    fi
    echo

    if ! command -v qm >/dev/null 2>&1 && ! command -v pct >/dev/null 2>&1; then
        echo "错误: 未检测到 Proxmox VE 环境 (qm / pct 均不可用)" >&2
        return 1
    fi

    local -a TARGET_IDS=("$@")
    local mode_desc
    if [[ ${#TARGET_IDS[@]} -gt 0 ]]; then
        mode_desc="指定实例 (${#TARGET_IDS[@]} 个)"
    else
        mode_desc="全部 VM 虚拟机与 LXC 容器"
    fi
    echo "检查模式: $mode_desc"
    echo

    local -a GUESTS
    if [[ ${#TARGET_IDS[@]} -gt 0 ]]; then
        local tid tkind
        for tid in "${TARGET_IDS[@]}"; do
            [[ -z "$tid" ]] && continue
            if tkind=$(pve_find_guest_type "$tid"); then
                GUESTS+=("${tkind}:${tid}")
            else
                GUESTS+=("MISSING:${tid}")
            fi
        done
    else
        pve_list_all_guests
        mapfile -t GUESTS < <(printf '%s' "$PVE_GUEST_IDS")
    fi

    if [[ ${#GUESTS[@]} -eq 0 ]]; then
        echo "未发现需要检查的 PVE 实例。"
        return 0
    fi

    echo "发现 ${#GUESTS[@]} 个待检查实例"
    echo

    {
        echo "PVE 虚拟机/容器状态报告"
        echo "生成时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "节点:     $PVE_NODE"
        echo "检查模式: $mode_desc"
        echo "=================================================="
        echo
    } > "$report_file"

    local total_count=0 running_count=0 stopped_count=0
    local suspended_count=0 missing_count=0 abnormal_count=0

    local guest_ref GUEST_VMID GUEST_TYPE GUEST_ENDPOINT GUEST_STATUS GUEST_NAME GUEST_METRICS
    local cpu mem net blk
    for guest_ref in "${GUESTS[@]}"; do
        [[ -z "$guest_ref" ]] && continue
        ((total_count++))
        GUEST_VMID="${guest_ref#*:}"

        if ! pve_guest_status "$guest_ref"; then
            ((missing_count++))
            ((abnormal_count++))
            printf "  %-24s | %-12s | %-10s | %s\n" \
                "$GUEST_VMID" "NOT FOUND" "-" "-" >> "$report_file"
            echo "处理: $GUEST_VMID (NOT FOUND)"
            continue
        fi

        case "$GUEST_STATUS" in
            running)
                ((running_count++))
                ;;
            stopped)
                ((stopped_count++))
                ((abnormal_count++))
                ;;
            paused | suspended)
                ((suspended_count++))
                ((abnormal_count++))
                ;;
            *)
                ((stopped_count++))
                ((abnormal_count++))
                ;;
        esac

        echo "处理: $GUEST_VMID ($GUEST_NAME / $GUEST_STATUS)"
        {
            echo "--------------------------------------------------"
            echo "类型: $GUEST_TYPE"
            echo "ID:   $GUEST_VMID"
            echo "名称: $GUEST_NAME"
            echo "状态: $GUEST_STATUS"
            echo "--------------------------------------------------"
        } >> "$report_file"

        cpu="-" mem="-" net="-" blk="-"
        if [[ "$GUEST_STATUS" == "running" ]]; then
            pve_guest_metrics
            if [[ -n "$GUEST_METRICS" ]]; then
                IFS='|' read -r cpu mem net blk <<< "$GUEST_METRICS"
            fi
        fi

        {
            printf "  %-10s %s\n" "CPU:"     "$cpu"
            printf "  %-10s %s\n" "内存:"     "$mem"
            printf "  %-10s %s\n" "网络IO:"   "$net"
            printf "  %-10s %s\n" "磁盘IO:"   "$blk"
        } >> "$report_file"
        echo >> "$report_file"
    done

    {
        echo "=================================================="
        echo "汇总"
        echo "=================================================="
        echo "实例总数:       $total_count"
        echo "运行中:         $running_count"
        echo "停止/异常:      $stopped_count"
        echo "挂起:           $suspended_count"
        echo "未找到:         $missing_count"
        echo
        echo "报告结束"
    } >> "$report_file"

    cat "$report_file"

    if [[ $PUSH_ENABLED -eq 1 ]]; then
        local push_title push_body
        if [[ $abnormal_count -gt 0 ]]; then
            push_title="⚠️ PVE 实例状态异常"
        else
            push_title="✅ PVE 实例状态正常"
        fi

        push_body=$(printf "节点: %s\n检查模式: %s\n实例总计: %d\n运行中: %d\n停止/异常: %d\n挂起: %d\n未找到: %d\n\n详细报告: %s" \
            "$PVE_NODE" "$mode_desc" "$total_count" "$running_count" "$stopped_count" "$suspended_count" "$missing_count" "$report_file")

        local json_payload
        if command -v python3 >/dev/null 2>&1; then
            json_payload=$(printf '%s' "$push_body" | python3 -c '
import sys, json
d = {"title": sys.argv[1], "body": sys.stdin.read(), "group": sys.argv[2], "sound": "alarm"}
if len(sys.argv) > 3 and sys.argv[3]:
    d["icon"] = sys.argv[3]
print(json.dumps(d, ensure_ascii=False))
' "$push_title" "$group_name" "${BARK_ICON:-}")
        else
            local escaped_body escaped_icon icon_part
            escaped_body=$(printf '%s' "$push_body" | sed ':a;N;$!ba;s/\\/\\\\/g; s/"/\\"/g; s/\n/\\n/g')
            if [[ -n "${BARK_ICON:-}" ]]; then
                escaped_icon=$(printf '%s' "$BARK_ICON" | sed 's/\\/\\\\/g; s/"/\\"/g')
                icon_part=",\"icon\":\"$escaped_icon\""
            else
                icon_part=""
            fi
            json_payload=$(printf '{"title":"%s","body":"%s","group":"%s","sound":"alarm"%s}' \
                "$push_title" "$escaped_body" "$group_name" "$icon_part")
        fi

        if curl -sS -X POST "$BARK_SERVER/$BARK_KEY" \
            -H 'Content-Type: application/json; charset=utf-8' \
            -d "$json_payload" >/dev/null; then
            echo "Bark 推送已发送 (服务器: $BARK_SERVER)"
        else
            echo "Bark 推送失败，请检查服务器地址和 Key。" >&2
        fi
    else
        echo
        echo "未启用推送 (Bark 配置无效或用户跳过)。"
    fi

    return 0
}

if [[ "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
    check_pve_guest_status "$@"
    exit $?
fi
__CMDBOX_PVE_BARK_INST__

    if ! bash -n "$BARK_SCRIPT_LOCAL" 2>/dev/null; then
        log_error "生成的脚本语法检查失败，请检查"
        sep_line
        break_end
        return 1
    fi

    chmod +x "$BARK_SCRIPT_LOCAL"
    log_ok "脚本已安装: ${BARK_SCRIPT_LOCAL}"

    echo
    read -r -e -p "$(echo -e "${gl_huang}是否立即运行脚本进行配置/检测？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" run_now
    if [[ "$run_now" =~ ^[Yy]$ ]]; then
        echo
        bash "$BARK_SCRIPT_LOCAL"
    else
        log_info "可稍后执行: bash ${BARK_SCRIPT_LOCAL} [实例ID ...]"
    fi

    sep_line
    break_end
}

uninstall_bark_notify() {
    clear
    echo -e "${gl_zi}>>> 卸载 PVE Bark 通知${gl_bai}"
    sep_line

    if [[ ! -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本未安装: ${BARK_SCRIPT_LOCAL}"
        sep_line
        break_end
        return 0
    fi

    log_warn "将删除本地脚本: ${BARK_SCRIPT_LOCAL}"
    log_info "配置文件不会被删除（如需删除请使用菜单 4）"
    read -r -e -p "$(echo -e "${gl_hong}确认卸载？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消卸载"
        sep_line
        break_end
        return 0
    fi

    rm -f "$BARK_SCRIPT_LOCAL"
    log_ok "已删除本地脚本: ${BARK_SCRIPT_LOCAL}"
    sep_line
    break_end
}

edit_bark_config() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 编辑配置文件${gl_bai}"
    sep_line

    mkdir -p "$(dirname "$env_file")"
    if [[ ! -f "$env_file" ]]; then
        log_warn "配置文件不存在，将创建新文件: ${env_file}"
        cat > "$env_file" <<'EOF'
# Bark 通知配置（由 compose_bark / docker_bark / pve_bark 共用）
# BARK_SERVER=https://api.day.app
# BARK_KEY=
# BARK_ICON=
# COMPOSE_DIR=/vol1/1000/compose
EOF
        chmod 600 "$env_file"
        log_ok "已创建配置模板: ${env_file}"
    fi

    local editor=""
    if command -v nano >/dev/null 2>&1; then
        editor="nano"
    elif command -v vim >/dev/null 2>&1; then
        editor="vim"
    elif command -v vi >/dev/null 2>&1; then
        editor="vi"
    else
        log_error "未找到可用编辑器（nano/vim/vi）"
        log_info "你可以手动编辑: ${env_file}"
        sep_line
        break_end
        return 1
    fi

    log_info "使用编辑器打开: ${env_file}"
    "$editor" "$env_file"

    if bash -n "$env_file" 2>/dev/null; then
        log_ok "配置文件语法检查通过"
    else
        log_warn "配置文件语法检查未通过，请检查内容"
    fi
    sep_line
    break_end
}

delete_bark_config() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 删除配置文件${gl_bai}"
    sep_line

    if [[ ! -f "$env_file" ]]; then
        log_warn "配置文件不存在: ${env_file}"
        sep_line
        break_end
        return 0
    fi

    log_warn "将删除配置文件: ${env_file}"
    log_info "该配置由 compose_bark / docker_bark / pve_bark 共用，删除后三者均受影响"
    read -r -e -p "$(echo -e "${gl_hong}确认删除？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消删除"
        sep_line
        break_end
        return 0
    fi

    rm -f "$env_file"
    log_ok "已删除配置文件: ${env_file}"
    sep_line
    break_end
}

get_bark_cron_line() {
    crontab -l 2>/dev/null | grep -F "$BARK_CRON_MARK" | head -n 1 || true
}

show_cron_status() {
    local cron_line
    cron_line="$(get_bark_cron_line)"
    if [[ -n "$cron_line" ]]; then
        echo -e "${gl_bai}计划任务：${gl_lv}已添加${gl_bai}"
        echo -e "${gl_bai}任务内容：${gl_hui}${cron_line}${gl_bai}"
    else
        echo -e "${gl_bai}计划任务：${gl_huang}未添加${gl_bai}"
    fi
}

add_bark_cron() {
    clear
    echo -e "${gl_zi}>>> 添加计划任务${gl_bai}"
    sep_line

    if [[ ! -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本未安装: ${BARK_SCRIPT_LOCAL}"
        log_info "请先选择菜单 1 安装 Bark 通知脚本"
        sep_line
        break_end
        return 0
    fi

    if ! command -v crontab >/dev/null 2>&1; then
        log_error "未找到 crontab 命令，请先安装 cron/cronie 服务"
        sep_line
        break_end
        return 1
    fi

    local existing
    existing="$(get_bark_cron_line)"
    if [[ -n "$existing" ]]; then
        log_warn "已存在计划任务："
        echo -e "  ${gl_hui}${existing}${gl_bai}"
        read -r -e -p "$(echo -e "${gl_huang}是否覆盖现有任务？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            log_info "已取消"
            sep_line
            break_end
            return 0
        fi
    fi

    local schedule
    read -r -e -p "$(echo -e "${gl_bai}请输入 cron 表达式 (${gl_huang}默认: ${BARK_CRON_SCHEDULE_DEFAULT}${gl_bai}): ")" schedule
    schedule="${schedule:-$BARK_CRON_SCHEDULE_DEFAULT}"
    if [[ -z "$schedule" ]]; then
        log_error "cron 表达式不能为空"
        sep_line
        break_end
        return 1
    fi

    local cron_cmd cron_line tmp
    cron_cmd="bash ${BARK_SCRIPT_LOCAL} >> ${BARK_CRON_LOG} 2>&1"
    cron_line="${schedule} ${cron_cmd} ${BARK_CRON_MARK}"

    tmp="$(mktemp /tmp/pve_bark_cron.XXXXXX)"
    crontab -l 2>/dev/null | grep -vF "$BARK_CRON_MARK" > "$tmp" || true
    echo "$cron_line" >> "$tmp"
    if crontab "$tmp"; then
        rm -f "$tmp"
        log_ok "计划任务已添加"
        echo -e "${gl_bai}任务内容：${gl_hui}${cron_line}${gl_bai}"
        log_info "日志文件: ${BARK_CRON_LOG}"
    else
        rm -f "$tmp"
        log_error "添加计划任务失败"
    fi
    sep_line
    break_end
}

delete_bark_cron() {
    clear
    echo -e "${gl_zi}>>> 删除计划任务${gl_bai}"
    sep_line

    if ! command -v crontab >/dev/null 2>&1; then
        log_error "未找到 crontab 命令"
        sep_line
        break_end
        return 1
    fi

    local existing
    existing="$(get_bark_cron_line)"
    if [[ -z "$existing" ]]; then
        log_warn "未找到 PVE Bark 计划任务"
        sep_line
        break_end
        return 0
    fi

    log_info "当前任务："
    echo -e "  ${gl_hui}${existing}${gl_bai}"
    read -r -e -p "$(echo -e "${gl_hong}确认删除该计划任务？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消删除"
        sep_line
        break_end
        return 0
    fi

    local tmp
    tmp="$(mktemp /tmp/pve_bark_cron.XXXXXX)"
    crontab -l 2>/dev/null | grep -vF "$BARK_CRON_MARK" > "$tmp" || true
    if crontab "$tmp"; then
        rm -f "$tmp"
        log_ok "计划任务已删除"
    else
        rm -f "$tmp"
        log_error "删除计划任务失败"
    fi
    sep_line
    break_end
}


test_bark_notify() {
    clear
    echo -e "${gl_zi}>>> 测试Bark通知${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    if [[ ! -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本未安装: ${BARK_SCRIPT_LOCAL}"
        log_info "请先选择菜单 1 安装 Bark 通知脚本"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    log_info "立即执行: ${BARK_SCRIPT_LOCAL}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    bash "$BARK_SCRIPT_LOCAL"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

show_menu() {
    clear
    show_status
    show_cron_status
    echo
    echo -e "${gl_zi}>>> PVE Bark通知管理${gl_bai}"
    sep_line
    echo -e "${gl_lv}1.${gl_bai} 安装Bark通知  ${gl_lv}2.${gl_bai} 卸载Bark通知"
    echo -e "${gl_lv}3.${gl_bai} 编辑配置文件  ${gl_lv}4.${gl_bai} 删除配置文件"
    echo -e "${gl_lv}5.${gl_bai} 添加计划任务  ${gl_lv}6.${gl_bai} 删除计划任务"
    echo -e "${gl_lv}7.${gl_bai} 测试Bark通知"
    sep_line
    echo -e "${gl_hong}0.${gl_bai} 退出脚本"
    sep_line
}

main() {
    while true; do
        show_menu
        read -r -e -p "$(echo -e "${gl_bai}请输入你的选择: ")" choice
        case "$choice" in
            1) install_bark_notify ;;
            2) uninstall_bark_notify ;;
            3) edit_bark_config ;;
            4) delete_bark_config ;;
            5) add_bark_cron ;;
            6) delete_bark_cron ;;
            7) test_bark_notify ;;
            0) exit_script ;;
            *) handle_invalid_input ;;
        esac
    done
}

main "$@"
