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
