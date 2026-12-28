#!/bin/bash

set -uo pipefail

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

log_info() {
    echo -e "${gl_lan}[信息]${gl_bai} $*"
}

log_ok() {
    echo -e "${gl_lv}[成功]${gl_bai} $*"
}

log_warn() {
    echo -e "${gl_huang}[警告]${gl_bai} $*"
}

log_error() {
    echo -e "${gl_hong}[错误]${gl_bai} $*" >&2
}

section() {
    echo -e "${gl_zi}>>> $1${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
}

die() {
    log_error "$*"
    exit 1
}

cancel_return() {
    log_info "输入 0，已取消操作"
    return 1
}

trim_space() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

sleep_fractional() {
    local seconds=$1

    if sleep "$seconds" 2>/dev/null; then
        return 0
    fi

    if command -v perl >/dev/null 2>&1; then
        perl -e "select(undef, undef, undef, $seconds)"
        return 0
    fi

    if command -v python3 >/dev/null 2>&1; then
        python3 -c "import time; time.sleep($seconds)"
        return 0
    fi

    if command -v python >/dev/null 2>&1; then
        python -c "import time; time.sleep($seconds)"
        return 0
    fi

    local int_seconds
    int_seconds=$(echo "$seconds" | awk '{print int($1+0.999)}')
    sleep "$int_seconds"
}

break_end() {
    echo -e "${gl_lv}操作完成${gl_bai}"
    echo -e "${gl_bai}按任意键继续 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    read -r -n 1 -s -r -p ""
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
    local i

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

docker_compose_run() {
    local yml_file="$1"
    shift
    local out ret

    if command -v docker-compose >/dev/null 2>&1; then
        out=$(docker-compose -f "$yml_file" "$@" 2>&1)
        ret=$?
    elif docker compose version >/dev/null 2>&1; then
        out=$(docker compose -f "$yml_file" "$@" 2>&1)
        ret=$?
    else
        log_error "未找到 docker-compose 或 docker compose 命令"
        return 1
    fi

    if [[ -n "$out" ]]; then
        echo "$out"
    fi

    return "$ret"
}

check_compose_command() {
    if command -v docker-compose >/dev/null 2>&1; then
        return 0
    fi

    if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
        return 0
    fi

    die "缺少命令：docker-compose 或 docker compose"
}

usage() {
    cat <<EOF
用法：
  $0 [项目目录或 Compose 文件]
  $0

说明：
  不传参数时进入交互模式；直接回车使用当前目录。
  脚本将创建并启动 Compose 项目中的所有服务，然后查看状态。
  交互输入中输入 0 可取消。
EOF
}

INPUT_PATH=""
COMPOSE_FILE=""
PROJECT_NAME=""
SERVICE_NAMES=()

parse_args() {
    local input_path

    case "${1:-}" in
        -h|--help)
            usage
            exit_script
            ;;
    esac

    if [[ $# -gt 1 ]]; then
        die "参数过多，最多只接受一个路径参数"
    fi

    INPUT_PATH="${1:-}"

    if [[ -z "$INPUT_PATH" ]]; then
        clear
        echo
        section "选择 Compose 项目"
        echo -e "直接回车使用当前目录：${gl_lan}${PWD}${gl_bai}"
        read -r -e -p "请输入项目目录或 docker-compose 文件路径：" input_path
        input_path=$(trim_space "$input_path")

        if [[ "$input_path" == "0" ]]; then
            cancel_return || return 1
        fi

        INPUT_PATH="${input_path:-$PWD}"
    fi

    if [[ "$INPUT_PATH" == "0" ]]; then
        cancel_return || return 1
    fi
}

resolve_compose_file() {
    local input="$1"
    local file

    if [[ ! -e "$input" ]]; then
        die "路径不存在：$input"
    fi

    if [[ -d "$input" ]]; then
        for file in docker-compose.yml docker-compose.yaml compose.yml compose.yaml; do
            if [[ -f "$input/$file" ]]; then
                COMPOSE_FILE="$input/$file"
                return 0
            fi
        done

        die "目录中未找到 docker-compose.yml、docker-compose.yaml、compose.yml 或 compose.yaml：$input"
    fi

    if [[ -f "$input" ]]; then
        COMPOSE_FILE="$input"
        return 0
    fi

    die "不是有效文件或目录：$input"
}

normalize_compose_path() {
    local compose_dir
    local compose_name

    compose_dir=$(cd "$(dirname "$COMPOSE_FILE")" && pwd -P) || die "无法定位 Compose 目录：$COMPOSE_FILE"
    compose_name=$(basename "$COMPOSE_FILE")
    COMPOSE_FILE="$compose_dir/$compose_name"
    PROJECT_NAME=$(basename "$compose_dir")
}

load_services() {
    local services_output
    local service

    SERVICE_NAMES=()

    if ! services_output=$(docker_compose_run "$COMPOSE_FILE" config --services); then
        log_error "无法读取 Compose 服务，请检查配置文件"
        [[ -n "$services_output" ]] && echo "$services_output" >&2
        return 1
    fi

    while IFS= read -r service; do
        [[ -z "$service" ]] && continue
        SERVICE_NAMES+=("$service")
    done <<<"$services_output"

    if [[ "${#SERVICE_NAMES[@]}" -eq 0 ]]; then
        log_error "无法读取 Compose 服务，请检查配置文件"
        return 1
    fi
}

translate_status() {
    local status="$1"

    case "$status" in
        Up*)
            echo -e "${gl_lv}运行中${gl_bai}"
            ;;
        Exited*)
            echo -e "${gl_hong}已停止${gl_bai}"
            ;;
        Restarting*)
            echo -e "${gl_huang}重启中${gl_bai}"
            ;;
        Paused*)
            echo -e "${gl_huang}已暂停${gl_bai}"
            ;;
        Dead*)
            echo -e "${gl_hong}异常${gl_bai}"
            ;;
        Created*)
            echo -e "${gl_lan}已创建${gl_bai}"
            ;;
        *)
            echo -e "${gl_hui}${status}${gl_bai}"
            ;;
    esac
}

translate_restart_policy() {
    local policy="$1"

    case "$policy" in
        no|"")
            echo "不重启"
            ;;
        always)
            echo "总是重启"
            ;;
        unless-stopped)
            echo "除非手动停止"
            ;;
        on-failure)
            echo "失败后重启"
            ;;
        *)
            echo "$policy"
            ;;
    esac
}

format_time_local() {
    local value="$1"

    if [[ -z "$value" || "$value" == "0001-01-01T00:00:00Z" ]]; then
        echo "无"
        return 0
    fi

    local ts
    ts=$(date -d "$value" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || true)
    if [[ -z "$ts" ]]; then
        echo "$value"
        return 0
    fi

    echo "$ts"
}

format_memory_limit() {
    local bytes="$1"

    if [[ -z "$bytes" || ! "$bytes" =~ ^[0-9]+$ || "$bytes" -eq 0 ]]; then
        echo "无限制"
        return 0
    fi

    if (( bytes % 1073741824 == 0 )); then
        printf '%dGiB\n' "$((bytes / 1073741824))"
        return 0
    fi

    if (( bytes % 1048576 == 0 )); then
        printf '%dMiB\n' "$((bytes / 1048576))"
        return 0
    fi

    if (( bytes >= 1073741824 )); then
        awk "BEGIN {printf \"%.2fGiB\\n\", $bytes/1073741824}"
        return 0
    fi

    awk "BEGIN {printf \"%.2fMiB\\n\", $bytes/1048576}"
}

format_cpu_limit() {
    local nano="$1"

    if [[ -z "$nano" || ! "$nano" =~ ^[0-9]+$ || "$nano" -eq 0 ]]; then
        echo "无限制"
        return 0
    fi

    awk "BEGIN {v=$nano/1000000000; if (v==int(v)) printf \"%d\\n\", v; else printf \"%.2f\\n\", v}"
}

format_resource_limit() {
    local memory_bytes="$1"
    local nano_cpus="$2"
    local mem cpu

    mem=$(format_memory_limit "$memory_bytes")
    cpu=$(format_cpu_limit "$nano_cpus")
    printf '内存 %s / CPU %s\n' "$mem" "$cpu"
}

format_error_info() {
    local oom="$1"
    local error="$2"

    if [[ "$oom" == "true" && -n "$error" ]]; then
        printf 'OOMKilled; %s\n' "$error"
        return 0
    fi

    if [[ "$oom" == "true" ]]; then
        echo "OOMKilled"
        return 0
    fi

    if [[ -n "$error" ]]; then
        echo "$error"
        return 0
    fi

    echo "无"
}

get_container_details() {
    local container_name="$1"
    local fmt raw
    local cid restart started_at created_at finished_at oom error mem_limit nano_cpus
    local running_time started_ts now_ts seconds

    fmt='{{.Id}}{{"\t"}}{{.HostConfig.RestartPolicy.Name}}{{"\t"}}{{.State.StartedAt}}{{"\t"}}{{.Created}}{{"\t"}}{{.State.FinishedAt}}{{"\t"}}{{.State.OOMKilled}}{{"\t"}}{{.State.Error}}{{"\t"}}{{.HostConfig.Memory}}{{"\t"}}{{.HostConfig.NanoCpus}}'
    raw=$(docker inspect --format "$fmt" "$container_name" 2>/dev/null || true)

    if [[ -z "$raw" ]]; then
        printf '无\n无\n无\n无\n无\n无\n内存 无限制 / CPU 无限制\n无\n'
        return 0
    fi

    IFS=$'\t' read -r cid restart started_at created_at finished_at oom error mem_limit nano_cpus <<< "$raw"

    if [[ -n "${cid:-}" ]]; then
        printf '%.12s\n' "$cid"
    else
        echo "无"
    fi

    translate_restart_policy "${restart:-}"

    if [[ -z "${started_at:-}" || "${started_at:-}" == "0001-01-01T00:00:00Z" ]]; then
        echo "无"
    else
        started_ts=$(date -d "$started_at" +%s 2>/dev/null || true)
        now_ts=$(date +%s)
        if [[ -n "$started_ts" && "$started_ts" =~ ^[0-9]+$ ]]; then
            seconds=$((now_ts - started_ts))
            (( seconds < 0 )) && seconds=0
            printf '%d天 %d小时 %d分钟\n' "$((seconds / 86400))" "$((seconds % 86400 / 3600))" "$((seconds % 3600 / 60))"
        else
            echo "未知"
        fi
    fi

    format_time_local "${created_at:-}"
    format_time_local "${started_at:-}"
    format_time_local "${finished_at:-}"
    format_resource_limit "${mem_limit:-0}" "${nano_cpus:-0}"
    format_error_info "${oom:-false}" "${error:-}"
}

get_host_ip() {
    local ip

    ip=$(hostname -I 2>/dev/null | awk '{print $1}')

    if [[ -z "$ip" ]]; then
        ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i == "src") {print $(i+1); exit}}')
    fi

    printf '%s' "$ip"
}

# 从端口字符串中提取宿主端口
# 支持：
# 0.0.0.0:8060->8080/tcp
# [::]:8060->8080/tcp
# 0.0.0.0:8060-8061->8080-8081/tcp
extract_host_ports() {
    local ports="$1"
    local item host_port
    local -a result=()

    # 逗号分隔多个端口映射
    IFS=',' read -ra port_items <<< "$ports"

    for item in "${port_items[@]}"; do
        item=$(trim_space "$item")
        [[ -z "$item" ]] && continue

        # 取箭头左侧的宿主地址和端口
        host_port="${item%%->*}"
        host_port="${host_port##*:}"

        # 去除协议后缀及 IPv6 括号
        host_port="${host_port#\[}"
        host_port="${host_port%\]}"
        host_port="${host_port%%/*}"

        [[ -n "$host_port" ]] && result+=("$host_port")
    done

    printf '%s\n' "${result[@]}"
}

show_access_links() {
    local ports="$1"
    local ip
    local port
    local seen=""

    ip=$(get_host_ip)

    if [[ -z "$ip" ]]; then
        echo -e "访问链接：${gl_hui}无法自动获取主机 IP${gl_bai}"
        return 0
    fi

    while IFS= read -r port; do
        [[ -z "$port" ]] && continue

        # 避免同一端口重复显示
        case " $seen " in
            *" $port "*) continue ;;
        esac
        seen="$seen $port"

        # 单端口直接显示
        if [[ "$port" != *-* ]]; then
            echo -e "访问链接：${gl_lv}http://${ip}:${port}${gl_bai}"
        else
            # 端口范围只显示起始端口，避免一次输出大量地址
            local start_port="${port%%-*}"
            echo -e "访问链接：${gl_lv}http://${ip}:${start_port}${gl_bai}（端口范围：${port}）"
        fi
    done < <(extract_host_ports "$ports")
}

show_empty_service() {
    local service="$1"

    printf '服务名称：%-20s\n' "$service"
    echo -e "容器名称：${gl_hui}无${gl_bai}"
    echo -e "容器 ID：${gl_hui}无${gl_bai}"
    echo -e "容器状态：${gl_huang}未创建/已删除${gl_bai}"
    echo -e "运行时长：${gl_hui}无${gl_bai}"
    echo -e "重启策略：${gl_hui}无${gl_bai}"
    echo -e "创建时间：${gl_hui}无${gl_bai}"
    echo -e "启动时间：${gl_hui}无${gl_bai}"
    echo -e "结束时间：${gl_hui}无${gl_bai}"
    echo -e "资源限制：${gl_hui}无${gl_bai}"
    echo -e "错误信息：${gl_hui}无${gl_bai}"
    echo -e "容器端口：${gl_hui}无${gl_bai}"
}

show_container_info() {
    local service="$1"
    local container_info="$2"
    local name
    local status
    local ports
    local cn_status
    local container_id restart_policy running_time created_at started_at finished_at resource_limit error_info

    while IFS='|' read -r name status ports; do
        [[ -z "$name" ]] && continue

        cn_status=$(translate_status "$status")
        local details
        mapfile -t details < <(get_container_details "$name")
        container_id="${details[0]:-无}"
        restart_policy="${details[1]:-无}"
        running_time="${details[2]:-无}"
        created_at="${details[3]:-无}"
        started_at="${details[4]:-无}"
        finished_at="${details[5]:-无}"
        resource_limit="${details[6]:-无}"
        error_info="${details[7]:-无}"

        printf '服务名称：%-20s\n' "$service"
        echo -e "容器名称：${gl_lan}${name}${gl_bai}"
        echo -e "容器 ID：${gl_lan}${container_id}${gl_bai}"
        echo -e "容器状态：${cn_status}"
        echo -e "运行时长：${gl_lan}${running_time}${gl_bai}"
        echo -e "重启策略：${gl_huang}${restart_policy}${gl_bai}"
        echo -e "创建时间：${gl_lan}${created_at}${gl_bai}"
        echo -e "启动时间：${gl_lan}${started_at}${gl_bai}"
        echo -e "结束时间：${gl_lan}${finished_at}${gl_bai}"
        echo -e "资源限制：${gl_lan}${resource_limit}${gl_bai}"
        echo -e "错误信息：${gl_lan}${error_info}${gl_bai}"
        echo -e "容器端口：${ports:-无}"

        if [[ -n "$ports" ]]; then
            show_access_links "$ports"
        fi
    done <<<"$container_info"
}

show_compose_status() {
    local service
    local container_info

    echo
    section "查看容器状态"

    echo -e "项目名称：${gl_zi}${PROJECT_NAME}${gl_bai}"
    echo -e "配置文件：${gl_lan}${COMPOSE_FILE}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    for service in "${SERVICE_NAMES[@]}"; do
        if container_info=$(
            docker_compose_run "$COMPOSE_FILE" ps -a "$service" \
                --format '{{.Name}}|{{.Status}}|{{.Ports}}'
        ); then
            if [[ -n "$container_info" ]]; then
                show_container_info "$service" "$container_info"
            else
                show_empty_service "$service"
            fi
        else
            log_warn "服务 $service 状态查询失败"
            show_empty_service "$service"
        fi
    done
}

start_compose() {
    local service

    clear
    echo
    section "启动容器"

    echo -e "项目名称：${gl_zi}${PROJECT_NAME}${gl_bai}"
    echo -e "配置文件：${gl_lan}${COMPOSE_FILE}${gl_bai}"
    echo -e "识别到的服务："

    for service in "${SERVICE_NAMES[@]}"; do
        echo -e "  - ${gl_lan}${service}${gl_bai}"
    done

    echo
    log_info "开始创建并启动容器 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"

    if ! docker_compose_run "$COMPOSE_FILE" up -d; then
        log_error "容器启动失败，请检查日志"
        return 1
    fi

    echo
    log_ok "启动完成"

    sleep_fractional 2

    show_compose_status
}

main() {
    parse_args "$@" || exit_script
    check_compose_command
    resolve_compose_file "$INPUT_PATH" || exit 1
    normalize_compose_path
    load_services || exit 1

    start_compose || exit 1

    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
    exit_script
}

main "$@"
