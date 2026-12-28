#!/bin/bash
# =============================================================================
# docker_bark_inst.sh
# 检查 Docker 容器状态与资源占用，生成报告并通过 Bark 推送
# 用法: ./docker_bark_inst.sh [容器名或ID ...]
#       无传参：检查当前所有运行中的容器（状态 + 资源占用）
#       传  参：仅检查指定的一个或多个容器
# 优先级: 位置参数(容器) > 环境变量 > bark.env > 交互输入
# 环境变量:
#   BARK_SERVER           Bark 服务器地址
#   BARK_KEY              Bark 设备 Key
#   BARK_ICON             通知图标 URL
#   BARK_ENV_FILE         配置文件路径 (默认 /root/.mobufan/bark.env)
# 配置文件: /root/.mobufan/bark.env  (BARK_SERVER / BARK_KEY / BARK_ICON)
#           只有交互输入的值才会写入文件；环境变量为临时覆盖
# 可 source 后调用: check_docker_container_status [容器名或ID ...]
# =============================================================================

set -uo pipefail

# ---------- 全局默认值（幂等赋值） ----------
BARK_SERVER_DEFAULT="${BARK_SERVER_DEFAULT:-https://api.day.app}"
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark.env}"
GROUP_NAME_DEFAULT="${GROUP_NAME_DEFAULT:-docker-status}"

# ---------- 配置文件保存 ----------

save_bark_env() {
    local dir old_umask existing_compose_dir=""

    if [[ -f "$BARK_ENV_FILE" ]]; then
        existing_compose_dir=$(
            set +u
            # shellcheck disable=SC1090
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

# ---------- Bark 校验 / 交互 ----------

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

# ---------- 容器信息采集 ----------

# 获取资源占用（通过 docker stats --no-stream），结果写入全局关联字符串
# 输出格式：名称|CPU|内存用量|内存占比|网络IO|块IO|PIDs
get_container_stats_map() {
    CONTAINER_STATS_MAP=""
    local line name cid cpu mem memp net blk pids
    while IFS=$'\t' read -r name cid cpu mem memp net blk pids; do
        [[ -z "$name" ]] && continue
        CONTAINER_STATS_MAP+="${name}|${cpu}|${mem}|${memp}|${net}|${blk}|${pids}"$'\n'
    done < <(docker stats --no-stream --format '{{.Name}}\t{{.Container}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}\t{{.PIDs}}' 2>/dev/null || true)
}

# ---------- 主逻辑 ----------

check_docker_container_status() {
    local BARK_ENV_FILE="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    local report_file="/tmp/docker-container-status-report-$$.txt"
    local group_name="$GROUP_NAME_DEFAULT"

    # 1) 保存调用者通过环境变量传入的值（优先级高于文件）
    local _env_bark_server="${BARK_SERVER:-}"
    local _env_bark_key="${BARK_KEY:-}"
    local _env_bark_icon="${BARK_ICON:-}"

    # 2) 初始化变量
    local BARK_KEY="" BARK_SERVER="$BARK_SERVER_DEFAULT" BARK_ICON=""
    local CONFIG_VALID=0 ICON_KEY_PRESENT=0 PUSH_ENABLED=0

    # 3) 加载文件
    if [[ -f "$BARK_ENV_FILE" ]]; then
        grep -q '^BARK_ICON=' "$BARK_ENV_FILE" && ICON_KEY_PRESENT=1
        if bash -n "$BARK_ENV_FILE" 2>/dev/null; then
            set -a
            # shellcheck disable=SC1090
            source "$BARK_ENV_FILE"
            set +a
        else
            echo "警告: $BARK_ENV_FILE 语法错误，已忽略" >&2
        fi
    else
        echo "提示: 配置文件不存在: $BARK_ENV_FILE"
    fi

    # 4) 环境变量覆盖（高于文件）
    [[ -n "$_env_bark_server" ]] && BARK_SERVER="$_env_bark_server"
    [[ -n "$_env_bark_key" ]] && BARK_KEY="$_env_bark_key"
    [[ -n "$_env_bark_icon" ]] && BARK_ICON="$_env_bark_icon"

    # 5) 显示 Bark 配置来源
    local _src=""
    if [[ -n "$_env_bark_key" ]]; then
        _src="环境变量"
    elif [[ -f "$BARK_ENV_FILE" && -n "$BARK_KEY" ]]; then
        _src="$BARK_ENV_FILE"
    fi
    [[ -n "$_src" ]] && echo "Bark 配置来源: $_src"

    # 6) 校验 Bark 配置
    if validate_bark_config; then
        CONFIG_VALID=1
        echo "Bark 配置有效"
    else
        echo "Bark 配置无效，需要配置"
    fi

    # 7) Bark icon 补充 / 首次配置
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

    # ---------- 依赖检查 ----------
    if ! command -v docker >/dev/null 2>&1; then
        echo "错误: 未找到 docker 命令" >&2
        return 1
    fi

    local -a TARGET_CONTAINERS=("$@")
    local mode_desc
    if [[ ${#TARGET_CONTAINERS[@]} -gt 0 ]]; then
        mode_desc="指定容器 (${#TARGET_CONTAINERS[@]} 个)"
    else
        mode_desc="当前运行中的容器"
    fi

    echo "检查模式: $mode_desc"
    echo

    # ---------- 采集运行中容器的资源统计 ----------
    local CONTAINER_STATS_MAP=""
    get_container_stats_map

    # ---------- 确定待检查容器列表 ----------
    local -a CONTAINERS
    if [[ ${#TARGET_CONTAINERS[@]} -gt 0 ]]; then
        CONTAINERS=("${TARGET_CONTAINERS[@]}")
    else
        mapfile -t CONTAINERS < <(docker ps --format '{{.Names}}' 2>/dev/null | sort)
    fi

    if [[ ${#CONTAINERS[@]} -eq 0 ]]; then
        echo "未发现需要检查的容器。"
        return 0
    fi

    echo "发现 ${#CONTAINERS[@]} 个待检查容器"
    echo

    # ---------- 报告初始化 ----------
    {
        echo "Docker 容器状态与资源占用报告"
        echo "生成时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "检查模式: $mode_desc"
        echo "=================================================="
        echo
    } > "$report_file"

    local total_count=0 running_count=0 stopped_count=0
    local unhealthy_count=0 restarting_count=0 missing_count=0 abnormal_count=0

    local target_raw cname cid state health restart_count status_raw
    local cpu mem memp net blk pids stats_line stats_name
    local inspect_fmt
    inspect_fmt='{{.Name}}{{"\t"}}{{.Id}}{{"\t"}}{{.State.Status}}{{"\t"}}{{.RestartCount}}'

    for target_raw in "${CONTAINERS[@]}"; do
        [[ -z "$target_raw" ]] && continue
        ((total_count++))

        status_raw=$(docker inspect --format "$inspect_fmt" "$target_raw" 2>/dev/null || true)
        if [[ -z "$status_raw" ]]; then
            ((missing_count++))
            ((abnormal_count++))
            printf "  %-24s | %-12s | %-12s | %-8s | %-10s\n" \
                "$target_raw" "NOT FOUND" "-" "-" "-" >> "$report_file"
            echo "处理: $target_raw (NOT FOUND)"
            continue
        fi

        IFS=$'\t' read -r cname cid state restart_count <<< "$status_raw"
        cname="${cname#/}"
        health="$(docker inspect --format '{{.State.Health.Status}}' "$target_raw" 2>/dev/null || true)"
        [[ -z "$health" ]] && health="none"

        case "$state" in
            running)
                ((running_count++))
                if [[ "$health" == "unhealthy" ]]; then
                    ((unhealthy_count++))
                    ((abnormal_count++))
                fi
                ;;
            restarting)
                ((restarting_count++))
                ((stopped_count++))
                ((abnormal_count++))
                ;;
            *)
                ((stopped_count++))
                ((abnormal_count++))
                ;;
        esac

        echo "处理: $cname ($state)"
        {
            echo "--------------------------------------------------"
            echo "容器: $cname"
            echo "ID:   ${cid:0:12}"
            echo "状态: $state / 健康: ${health:-none} / 重启次数: ${restart_count:-0}"
            echo "--------------------------------------------------"
        } >> "$report_file"

        cpu="-" mem="-" memp="-" net="-" blk="-" pids="-"
        while IFS='|' read -r stats_name cpu mem memp net blk pids; do
            if [[ "$stats_name" == "$cname" || "$stats_name" == "${cid:0:12}" || "$stats_name" == "$target_raw" ]]; then
                break
            fi
            cpu="-" mem="-" memp="-" net="-" blk="-" pids="-"
        done <<< "$CONTAINER_STATS_MAP"

        {
            printf "  %-10s %s\n" "CPU:"     "$cpu"
            printf "  %-10s %s (%s)\n" "内存:" "$mem" "$memp"
            printf "  %-10s %s\n" "网络IO:"  "$net"
            printf "  %-10s %s\n" "块IO:"    "$blk"
            printf "  %-10s %s\n" "PIDs:"    "$pids"
        } >> "$report_file"
        echo >> "$report_file"
    done

    # ---------- 汇总 ----------
    {
        echo "=================================================="
        echo "汇总"
        echo "=================================================="
        echo "容器总数:       $total_count"
        echo "运行中:         $running_count"
        echo "停止/异常:      $stopped_count"
        echo "不健康:         $unhealthy_count"
        echo "重启中:         $restarting_count"
        echo "未找到:         $missing_count"
        echo
        echo "报告结束"
    } >> "$report_file"

    cat "$report_file"

    # ---------- 推送 ----------
    if [[ $PUSH_ENABLED -eq 1 ]]; then
        local push_title push_body
        if [[ $abnormal_count -gt 0 ]]; then
            push_title="⚠️ Docker 容器状态异常"
        else
            push_title="✅ Docker 容器状态正常"
        fi

        push_body=$(printf "检查模式: %s\n容器总计: %d\n运行中: %d\n停止/异常: %d\n不健康: %d\n未找到: %d\n\n详细报告: %s" \
            "$mode_desc" "$total_count" "$running_count" "$stopped_count" "$unhealthy_count" "$missing_count" "$report_file")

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

# ---------- 入口 ----------
if [[ "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
    check_docker_container_status "$@"
    exit $?
fi
