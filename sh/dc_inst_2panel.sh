#!/bin/bash
set -uo pipefail

# ====================== 【可自定义配置区】 在这里修改所有默认参数 ======================
# 项目标题
DEFAULT_TITLE="2Panel 计划任务管理工具一键部署"

# 部署目录（不传参时的默认路径，仅存放 docker-compose.yml）
DEFAULT_COMPOSE_DIR="/vol1/1000/compose/2panel"

# 默认访问端口（宿主机映射端口，不传参时使用）
DEFAULT_PORT="8080"

# 默认容器名称（可自定义）
DEFAULT_CONTAINER_NAME="2panel"

# 镜像地址
DEFAULT_IMAGE="mobufan/2panel:latest"

# 容器内监听端口（容器内部固定 8080，不随宿主机端口变化）
DEFAULT_CONTAINER_PORT="8080"

# 宿主机数据目录（严格对应原始配置 /var/lib/2panel:/data）
DEFAULT_DATA_DIR="/var/lib/2panel"
# ==============================================================================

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
# 小数秒休眠：部分系统 sleep 不支持小数，逐级回退到 perl / python / awk 取整
sleep_fractional() {
    local seconds=$1
    if sleep "$seconds" 2>/dev/null; then return 0; fi
    if command -v perl >/dev/null 2>&1; then perl -e "select(undef, undef, undef, $seconds)"; return 0; fi
    if command -v python3 >/dev/null 2>&1; then python3 -c "import time; time.sleep($seconds)"; return 0; fi
    if command -v python >/dev/null 2>&1; then python -c "import time; time.sleep($seconds)"; return 0; fi
    local int_seconds=$(echo "$seconds" | awk '{print int($1+0.999)}')
    sleep "$int_seconds"
}

# 表格输出：有 column 命令就对齐，没有就原样输出
column_if_available() {
    if command -v column &> /dev/null; then
        column -t -s $'\t'
    else
        cat
    fi
}

# 操作完成后的按任意键继续
break_end() {
    echo -e "${gl_lv}操作完成${gl_bai}"
    echo -e "${gl_bai}按任意键继续 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    read -r -n 1 -s -r -p ""
    echo ""
    clear
}

# 返回上一级选单的过渡提示
cancel_return() {
    local menu_name="${1:-上一级选单}"
    echo -ne "${gl_lv}即将返回到 ${gl_huang}${menu_name}${gl_lv} ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    sleep_fractional 0.6
    echo ""
    clear
}

# 短退场动画（不退出进程，用于函数内返回）
exit_animation() {
    echo -ne "${gl_lv}即将退出 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}\c"
    sleep_fractional 0.5
    echo -ne "${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}\c"
    sleep_fractional 0.6
    echo ""
    clear
}

# 正常退出统一入口：spinner 动画 + exit 0，禁止裸 exit 0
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

# 非法输入提示（内部用 continue，只能在 while/case 循环中调用）
handle_invalid_input() {
    echo -ne "\r\033[K${gl_huang}无效的输入,请重新输入! ${gl_zi} 1 ${gl_huang} 秒后返回"
    sleep_fractional 1
    echo -ne "\r\033[K${gl_lv}无效的输入,请重新输入! ${gl_zi}0${gl_lv} 秒后返回"
    sleep_fractional 0.5
    echo -ne "\r\033[K"
    continue
}

# y/N 输入非法提示（返回 2，由调用方重来）
handle_y_n() {
    echo -e "${gl_hong}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_hong}。${gl_bai}"
    sleep 1
    echo -e "${gl_huang}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_huang}。${gl_bai}"
    sleep 1
    echo -e "${gl_lv}无效的选择，请输入 ${gl_bai}(${gl_lv}y${gl_bai}或${gl_hong}N${gl_bai})${gl_lv}。${gl_bai}"
    sleep 0.5
    return 2
}

# ====================== Docker Compose 统一调用（先旧命令，后插件） ======================
# 不要写死 docker-compose 或 docker compose：两类环境都要能跑。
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

root_use() {
    clear
    if [ "$EUID" -ne 0 ]; then
        echo -e "\n${gl_zi}>>> ROOT 登录检查 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        echo -e "${gl_huang}提示: ${gl_bai}该功能需要 root 用户才能运行！"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    return 0
}

is_valid_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    [ "$((10#$port))" -ge 1 ] && [ "$((10#$port))" -le 65535 ]
}

check_port_available() {
    local PORT="$1"
    if command -v ss >/dev/null 2>&1; then
        ss -tuln 2>/dev/null | grep -q ":${PORT} " && return 1
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tuln 2>/dev/null | grep -q ":${PORT} " && return 1
    fi
    return 0
}

get_free_port() {
    local start_port=$((10#$1))
    local port="$start_port"
    local max_port=$((start_port + 100))
    [ "$max_port" -gt 65535 ] && max_port=65535
    while [ "$port" -le "$max_port" ]; do
        if check_port_available "$port"; then
            echo "$port"
            return 0
        fi
        port=$((port + 1))
    done
    return 1
}

check_and_open_port() {
    local PORT="$1"
    if [ -z "$PORT" ]; then
        log_error "未指定端口"
        return 1
    fi

    if ! command -v iptables >/dev/null 2>&1; then
        log_warn "未检测到 iptables，跳过防火墙自动放行（如启用 firewalld / ufw / 云安全组，请手动放行 TCP ${PORT}）"
        return 0
    fi

    log_info "检查端口 ${gl_huang}${PORT}${gl_bai} 是否放行 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if iptables -L INPUT -n 2>/dev/null | grep -qE "dpt:${PORT}[[:space:]]|dpt:${PORT}$"; then
        log_ok "端口 ${PORT} 已放行，无需操作"
        return 0
    fi

    log_warn "端口 ${gl_hong}${PORT}${gl_bai} 未放行，正在开放 TCP ${PORT} ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    iptables -I INPUT -p tcp --dport "${PORT}" -j ACCEPT 2>/dev/null

    log_info "保存防火墙规则 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    local SAVED=0
    if command -v iptables-save >/dev/null 2>&1; then
        mkdir -p /etc/iptables 2>/dev/null
        if iptables-save > /etc/iptables/rules.v4 2>/dev/null; then
            SAVED=1
        fi
        if command -v ip6tables-save >/dev/null 2>&1; then
            ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true
        fi
    fi
    if [ "$SAVED" -eq 0 ] && command -v netfilter-persistent >/dev/null 2>&1; then
        (timeout 5 netfilter-persistent save >/dev/null 2>&1) &
        local SAVE_PID=$!
        local WAIT=0
        while kill -0 "$SAVE_PID" 2>/dev/null && [ "$WAIT" -lt 6 ]; do
            sleep 1
            WAIT=$((WAIT + 1))
        done
        if kill -0 "$SAVE_PID" 2>/dev/null; then
            kill -9 "$SAVE_PID" 2>/dev/null
            log_warn "netfilter-persistent 保存超时，已跳过"
        else
            wait "$SAVE_PID" 2>/dev/null && SAVED=1
        fi
    fi
    [ "$SAVED" -eq 0 ] && log_warn "未能自动持久化防火墙规则（若使用 firewalld / ufw 请对应手动放行），重启后可能需重新放行"
    log_ok "端口 ${gl_lv}${PORT}${gl_bai} 已开放"
}

docker_check_env() {
    if ! command -v docker &>/dev/null; then
        log_info "正在检查 Docker 运行环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        log_warn "Docker 未安装，即将自动安装 Docker 环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        bash <(curl -sSL https://gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_docker.sh)
        if ! command -v docker &>/dev/null; then
            log_error "Docker 安装失败，请手动安装后重试！"
            sleep 1
            exit 1
        fi
        log_ok "Docker 安装成功！"
    fi

    if ! command -v docker-compose &>/dev/null && ! docker compose version &>/dev/null 2>&1; then
        echo -e ""
        log_info "正在检查 Docker Compose 环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        log_warn "Docker Compose 未安装，即将自动安装 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        bash <(curl -sSL https://gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_compose.sh)
        if ! command -v docker-compose &>/dev/null && ! docker compose version &>/dev/null 2>&1; then
            log_error "Docker Compose 安装失败，请手动安装后重试！"
            sleep 1
            exit 1
        fi
        log_ok "Docker Compose 安装成功！"
    fi
}

clean_old_container() {
    local targets=("$@")
    local container_name confirm_rm
    for container_name in "${targets[@]}"; do
        if ! docker ps -a --filter "name=^/${container_name}$" --format "{{.Names}}" 2>/dev/null | grep -q "^${container_name}$"; then
            log_ok "容器 ${container_name} 不存在，跳过清理"
            continue
        fi

        confirm_rm=""
        if [ "${SKIP_CONFIRM:-0}" = "1" ]; then
            confirm_rm="y"
        else
            while true; do
                read -r -e -p "${gl_bai}检测到同名容器 ${gl_huang}${container_name}${gl_bai}，是否删除并重建 (${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai})（回车默认 N）：" confirm_rm || confirm_rm="N"
                case "$confirm_rm" in
                    y|Y|n|N|"") break ;;
                    *) handle_y_n ;;
                esac
            done
        fi

        if [[ "$confirm_rm" =~ ^[Yy]$ ]]; then
            log_info "正在停止并删除容器 ${gl_huang}${container_name}${gl_bai} ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
            docker rm -f "${container_name}" >/dev/null 2>&1
            log_ok "容器 ${container_name} 清理完成"
        else
            log_warn "已保留旧容器 ${container_name}，稍后由 Docker Compose 尝试覆盖重建"
        fi
    done
}

docker-ps-cn() {
    local filter_name="${1:-}"
    local docker_filter=""
    [ -n "$filter_name" ] && docker_filter="--filter name=${filter_name}"
    {
        printf "%s%s\t%s\t%s\t%s\t%s\t%s%s\n" "$gl_hui" "容器ID" "名称" "状态" "端口" "创建时间" "镜像" "$reset"
        docker ps $docker_filter --format "{{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}\t{{.RunningFor}}\t{{.Image}}" 2>/dev/null | \
        awk -v green="$gl_lv" -v yellow="$gl_huang" -v cyan="$gl_bufan" -v blue="$gl_lan" -v white="$gl_bai" -v reset="$reset" '
        BEGIN {FS="\t"; OFS="\t"}
        {
            time = $5
            gsub(/Less than a second/, "刚刚", time)
            gsub(/ days ago/, "天前", time)
            gsub(/ day ago/, "天前", time)
            gsub(/ hours ago/, "小时前", time)
            gsub(/ hour ago/, "小时前", time)
            gsub(/ minutes ago/, "分钟前", time)
            gsub(/ minute ago/, "分钟前", time)
            gsub(/ seconds ago/, "秒前", time)
            gsub(/ second ago/, "秒前", time)
            gsub(/About /, "", time)
            print cyan $1 reset, green $2 reset, yellow $3 reset, blue $4 reset, white time reset, $6
        }'
    } | column_if_available
}

# 等待健康检查接口就绪（最多等待 20 秒）
wait_for_healthz() {
    local port="$1"
    local i code=""
    for ((i=0; i<20; i++)); do
        if command -v curl >/dev/null 2>&1; then
            code=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 3 "http://127.0.0.1:${port}/api/healthz" 2>/dev/null || true)
        elif command -v wget >/dev/null 2>&1; then
            if wget -q -O /dev/null --timeout=3 "http://127.0.0.1:${port}/api/healthz" 2>/dev/null; then
                code="200"
            else
                code="000"
            fi
        else
            return 0
        fi
        [ "$code" = "200" ] && return 0
        sleep 1
    done
    return 1
}

# 通过认证状态接口获取未修改前的初始密码（需 POST 请求；改过密码后接口不再返回 defaultPassword）
fetch_default_password() {
    local port="$1"
    local resp=""
    if command -v curl >/dev/null 2>&1; then
        resp=$(curl -sS --max-time 5 -X POST -H "Content-Type: application/json" -d '{}' "http://127.0.0.1:${port}/api/auth/status" 2>/dev/null || true)
    elif command -v wget >/dev/null 2>&1; then
        resp=$(wget -qO- --timeout=5 --post-data='{}' --header='Content-Type: application/json' "http://127.0.0.1:${port}/api/auth/status" 2>/dev/null || true)
    fi
    [ -z "$resp" ] && return 0

    if command -v python3 >/dev/null 2>&1; then
        printf '%s' "$resp" | python3 -c 'import sys, json
try:
    d = json.load(sys.stdin)
    data = d.get("data") or {}
    if data.get("hasDefaultPasswd"):
        print(data.get("defaultPassword") or "")
except Exception:
    pass' 2>/dev/null || true
    else
        printf '%s' "$resp" | sed -n 's/.*"defaultPassword"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
    fi
}

deploy_app() {
    local COMPOSE_DIR="" HOST_PORT="" SKIP_CONFIRM="${SKIP_CONFIRM:-0}"
    local input_dir="" input_port=""
    local NEW_PORT LOCAL_IP arg INIT_PASSWORD="" HEALTH_STATE=""

    root_use || exit_script
    clear
    echo -e "${gl_zi}>>> ${DEFAULT_TITLE}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    docker_check_env

    # 提醒宿主机原生 systemd 版 2panel 冲突风险（不自动停止用户已有服务）
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet 2panel 2>/dev/null; then
        log_warn "检测到宿主机 systemd 服务 ${gl_huang}2panel${gl_huang} 正在运行（原生安装版，默认同样占用 8080 端口并使用 ${DEFAULT_DATA_DIR}）"
        log_warn "请勿让原生服务与 Docker 容器同时读写同一个 SQLite 数据库；如需迁移到 Docker，请先执行 ${gl_bai}systemctl stop 2panel${gl_huang} 备份后再部署"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    fi

    # 传参解析：数字作为宿主机端口，非数字作为部署目录，-y / --yes 跳过删除确认
    for arg in "$@"; do
        case "$arg" in
            -y|--yes)
                SKIP_CONFIRM="1"
                ;;
            -h|--help)
                echo "用法：$0 [宿主机端口] [部署目录] [-y|--yes]"
                echo "示例：$0 8080 ${DEFAULT_COMPOSE_DIR} -y"
                echo "默认：宿主机端口 ${DEFAULT_PORT} -> 容器端口 ${DEFAULT_CONTAINER_PORT}，数据目录 ${DEFAULT_DATA_DIR} -> /data"
                return 0
                ;;
            -*)
                log_warn "忽略未知参数：${arg}"
                ;;
            *)
                if [[ "$arg" =~ ^[0-9]+$ ]]; then
                    HOST_PORT="$arg"
                else
                    COMPOSE_DIR="$arg"
                fi
                ;;
        esac
    done

    if [ -z "${COMPOSE_DIR}" ]; then
        read -r -e -p "${gl_bai}请输入 docker-compose 存放路径（回车默认：${gl_huang}${DEFAULT_COMPOSE_DIR}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_dir || input_dir=""
        COMPOSE_DIR="${input_dir:-$DEFAULT_COMPOSE_DIR}"
    else
        log_info "已通过传参指定部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    fi
    [ "$COMPOSE_DIR" = "0" ] && { exit_script; return 0; }

    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    if ! mkdir -p "${COMPOSE_DIR}"; then
        log_error "目录创建失败：${COMPOSE_DIR}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    if ! cd "${COMPOSE_DIR}"; then
        log_error "进入目录失败：${COMPOSE_DIR}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    echo -e ""

    while true; do
        if [ -z "${HOST_PORT}" ]; then
            read -r -e -p "${gl_bai}请输入映射端口（回车默认：${gl_huang}${DEFAULT_PORT}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_port || input_port=""
            HOST_PORT="${input_port:-$DEFAULT_PORT}"
        else
            log_info "已通过传参指定端口：${gl_lv}${HOST_PORT}${gl_bai}"
        fi
        [ "$HOST_PORT" = "0" ] && { exit_script; return 0; }
        if is_valid_port "$HOST_PORT"; then
            break
        fi
        log_warn "端口 ${HOST_PORT} 无效，请输入 1-65535 之间的数字"
        HOST_PORT=""
    done

    # 清理旧容器放在端口检测之前：重装同名容器释放原端口后可继续沿用原端口
    clean_old_container "${DEFAULT_CONTAINER_NAME}"

    if ! check_port_available "$HOST_PORT"; then
        log_warn "端口 ${gl_hong}${HOST_PORT}${gl_bai} 已被占用"
        NEW_PORT=$(get_free_port "$((10#$HOST_PORT + 1))" || true)
        if [ -n "${NEW_PORT}" ]; then
            log_info "自动分配新端口：${gl_lv}${NEW_PORT}${gl_bai}"
            HOST_PORT="$NEW_PORT"
        else
            log_error "附近未找到可用端口，请手动指定其它端口"
            echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
            break_end
            return 1
        fi
    fi

    log_info "端口映射：${gl_lv}${HOST_PORT}:${DEFAULT_CONTAINER_PORT}${gl_bai}"
    check_and_open_port "${HOST_PORT}"

    if ! mkdir -p "${DEFAULT_DATA_DIR}"; then
        log_error "宿主机数据目录创建失败：${DEFAULT_DATA_DIR}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    if [ -f "${DEFAULT_DATA_DIR}/2panel.db" ]; then
        log_warn "数据目录 ${DEFAULT_DATA_DIR} 中已存在 2panel.db，将沿用原有数据库与登录密码（不会重新生成初始密码）"
    fi
    echo -e ""

    echo -e "${gl_huang}>>> 生成 ${gl_lv}docker-compose.yml${gl_huang} 文件 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    cat > docker-compose.yml << EOF
services:
  2panel:
    image: ${DEFAULT_IMAGE}
    container_name: ${DEFAULT_CONTAINER_NAME}
    restart: unless-stopped
    ports:
      - "${HOST_PORT}:${DEFAULT_CONTAINER_PORT}"
    volumes:
      - ${DEFAULT_DATA_DIR}:/data
    healthcheck:
      test: ["CMD", "wget", "-qO", "/dev/null", "http://127.0.0.1:8080/api/healthz"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 10s
EOF

    if [ ! -f "docker-compose.yml" ]; then
        log_error "配置文件创建失败"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    if ! docker_compose_run "docker-compose.yml" config -q; then
        log_error "docker-compose.yml 配置校验失败，请检查文件内容"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi
    log_ok "配置文件创建成功"

    echo -e ""
    echo -e "${gl_huang}>>> 尝试拉取镜像并启动容器 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    if ! docker_compose_run "docker-compose.yml" pull; then
        log_warn "镜像拉取失败，将尝试使用本地已有镜像启动"
    fi
    if docker_compose_run "docker-compose.yml" up -d; then
        log_ok "容器启动成功"
    else
        log_error "容器启动失败，请执行 docker logs ${DEFAULT_CONTAINER_NAME} 查看原因"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi

    echo -e ""
    log_info "等待服务健康检查就绪 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if wait_for_healthz "${HOST_PORT}"; then
        log_ok "健康检查接口 /api/healthz 已正常响应"
    else
        log_warn "暂未检测到 /api/healthz 正常响应，请稍后用 docker logs ${DEFAULT_CONTAINER_NAME} 查看启动日志"
    fi
    INIT_PASSWORD=$(fetch_default_password "${HOST_PORT}")
    HEALTH_STATE=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "${DEFAULT_CONTAINER_NAME}" 2>/dev/null || echo "unknown")

    echo -e ""
    echo -e "${gl_huang}>>> 容器运行状态${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    docker-ps-cn "${DEFAULT_CONTAINER_NAME}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "${LOCAL_IP}" ] && LOCAL_IP="服务器IP"
    log_info "部署完成！"
    log_info "访问地址：${gl_lv}http://${LOCAL_IP}:${HOST_PORT}${gl_bai}"
    log_info "本地访问：${gl_lv}http://127.0.0.1:${HOST_PORT}${gl_bai}"
    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    log_info "数据目录：${gl_huang}${DEFAULT_DATA_DIR}${gl_bai}（容器内 /data，保存 2panel.db、log/、task/）"
    log_info "健康状态：${gl_lv}${HEALTH_STATE}${gl_bai}"
    log_info "登录账号：${gl_lv}admin${gl_bai}"
    if [ -n "${INIT_PASSWORD}" ]; then
        log_info "初始密码：${gl_lv}${INIT_PASSWORD}${gl_bai}（当前仍为未修改的默认密码）"
        log_warn "首次登录后请立即点击右上角头像「修改密码」更换初始密码，修改后默认密码即失效"
    else
        log_info "初始密码：${gl_huang}未显示（数据目录非首次初始化或密码已修改）${gl_bai}"
    fi
    log_info "查询初始密码接口（POST）：${gl_huang}curl -sS -X POST -H 'Content-Type: application/json' -d '{}' http://127.0.0.1:${HOST_PORT}/api/auth/status${gl_bai}"
    log_info "查看启动日志密码：${gl_huang}docker logs ${DEFAULT_CONTAINER_NAME} 2>&1 | grep -i password${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

deploy_app "$@"
