#!/bin/bash
set -uo pipefail

# ====================== 【可自定义配置区】 在这里修改所有默认参数 ======================
# 项目标题
DEFAULT_TITLE="Corvus Web 安全网关 一键部署"

# 部署目录（不传参时的默认路径）
DEFAULT_COMPOSE_DIR="/vol1/1000/compose/corvus"

# 管理面板端口（HTTPS，不传参时使用）
DEFAULT_ADMIN_PORT="9443"

# 网关 HTTP / HTTPS 入口端口（不传参时使用）
DEFAULT_HTTP_PORT="80"
DEFAULT_HTTPS_PORT="443"

# 默认容器名称（可自定义）
DEFAULT_CONTAINER_NAME="corvus"

# 官方镜像（Apache 2.0 开源，OpenResty + Go 控制服务 + React 面板）
CORVUS_IMAGE="ghcr.io/corvus-gateway/gateway:latest"

# 镜像路径（与官方一致，镜像站中转时拼接在站名后面）
CORVUS_IMAGE_PATH="corvus-gateway/gateway:latest"

# GHCR 国内加速镜像站候选（按顺序尝试，可用环境变量 CORVUS_MIRRORS 覆盖，空格分隔）
DEFAULT_GHCR_MIRRORS="ghcr.nju.edu.cn ghcr.m.daocloud.io ghcr.dockerproxy.net"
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

check_port_available() {
    local PORT="$1"
    if ss -tuln | grep -q ":${PORT} "; then
        return 1
    elif netstat -tuln 2>/dev/null | grep -q ":${PORT} "; then
        return 1
    else
        return 0
    fi
}

get_free_port() {
    local start_port=$1
    local port=$start_port
    while ! check_port_available $port; do
        port=$((port + 1))
        if [ $port -gt $((start_port + 100)) ]; then
            echo ""
            return 1
        fi
    done
    echo $port
}

check_and_open_port() {
    local PORT="$1"
    [ -z "$PORT" ] && { log_error "未指定端口"; return 1; }
    if iptables -L INPUT -n 2>/dev/null | grep -qE "dpt:${PORT}[[:space:]]|dpt:${PORT}$"; then
        log_ok "端口 ${PORT} 已放行，无需操作"
        return 0
    fi
    log_warn "端口 ${PORT} 未放行，正在开放"
    iptables -I INPUT -p tcp --dport "${PORT}" -j ACCEPT 2>/dev/null
    iptables -I INPUT -p udp --dport "${PORT}" -j ACCEPT 2>/dev/null
    if command -v iptables-save >/dev/null 2>&1; then
        mkdir -p /etc/iptables 2>/dev/null
        iptables-save > /etc/iptables/rules.v4 2>/dev/null && log_ok "防火墙规则已保存"
    fi
    log_ok "端口 ${PORT} 已开放"
}

docker_check_env() {
    if ! command -v docker &>/dev/null; then
        log_warn "Docker 未安装，即将自动安装"
        bash <(curl -sSL gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_docker.sh)
        command -v docker &>/dev/null || { log_error "Docker 安装失败，请手动安装后重试"; sleep 1; exit 1; }
    fi
    if ! command -v docker-compose &>/dev/null; then
        log_warn "Docker Compose 未安装，即将自动安装"
        bash <(curl -sSL gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_compose.sh)
        command -v docker-compose &>/dev/null || { log_error "Docker Compose 安装失败，请手动安装后重试"; sleep 1; exit 1; }
    fi
}

clean_old_container() {
    local targets=("$@")
    for container_name in "${targets[@]}"; do
        if docker ps -a --filter "name=^/${container_name}$" --format "{{.Names}}" | grep -q "^${container_name}$"; then
            log_info "检测到容器 ${container_name}，正在停止并删除"
            docker rm -f "${container_name}" >/dev/null 2>&1
            log_ok "容器 ${container_name} 清理完成"
        else
            log_ok "容器 ${container_name} 不存在，跳过"
        fi
    done
}

docker-ps-cn() {
    local filter_name="$1"
    local docker_filter=""
    [ -n "$filter_name" ] && docker_filter="--filter name=${filter_name}"
    printf "%s%s\t%s\t%s\t%s\t%s\t%s%s\n" "$gl_hui" "容器ID" "名称" "状态" "端口" "创建时间" "镜像" "$reset"
    docker ps ${docker_filter} --format "{{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}\t{{.RunningFor}}\t{{.Image}}" \
        | awk -v cyan="$gl_lv" -v reset="$reset" 'BEGIN {FS="\t"; OFS="\t"} {gsub(/ days ago/,"天前"); gsub(/ hours ago/,"小时前"); gsub(/ minutes ago/,"分钟前"); gsub(/ seconds ago/,"秒前"); print cyan $2 reset, $3, $4, $5, $6}'
}

# 端口占用检查：空闲则沿用；被占用则给出空闲端口候选。
# 交互运行时询问是否改用候选端口，非交互（传参运行）时直接失败，避免静默改端口。
PORT_OUT=""
pick_free_port() {
    local port="$1"
    local label="$2"
    local free_port=""
    local answer=""

    PORT_OUT="$port"
    if check_port_available "$port"; then
        return 0
    fi

    free_port=$(get_free_port $((port + 1)))
    log_warn "${label}端口 ${port} 已被占用"
    if [ -z "${free_port}" ]; then
        log_error "附近 100 个端口内没有空闲端口，请手动指定 ${label}端口"
        return 1
    fi
    log_info "建议改用空闲端口：${free_port}"

    if [ -t 0 ]; then
        read -r -e -p "${gl_bai}是否改用 ${gl_huang}${free_port}${gl_bai} (${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai})：" answer
        case "${answer}" in
            y|Y) PORT_OUT="${free_port}"; return 0 ;;
            *) log_error "${label}端口 ${port} 被占用，已取消部署"; return 1 ;;
        esac
    fi
    log_error "非交互模式下端口冲突：请在命令中显式指定空闲的 ${label}端口"
    return 1
}

# 等待容器真正进入 running（镜像首次拉取较慢，最多等 60 秒）
wait_container_running() {
    local name="$1"
    local i=""
    local status=""
    for ((i=0; i<30; i++)); do
        status=$(docker inspect -f '{{.State.Status}}' "${name}" 2>/dev/null || true)
        [ "${status}" = "running" ] && return 0
        sleep_fractional 2
    done
    return 1
}

# 从容器日志中提取首次初始化令牌 setup_token
get_setup_token() {
    local name="$1"
    local i=""
    local token=""
    for ((i=0; i<20; i++)); do
        token=$(docker logs "${name}" 2>&1 \
            | grep -o 'setup_token[=: ]*[A-Za-z0-9._-]\{6,\}' \
            | head -n 1 \
            | sed 's/^setup_token[=: ]*//')
        [ -n "${token}" ] && { echo "${token}"; return 0; }
        sleep_fractional 3
    done
    return 1
}

# 拉取 Corvus 镜像：先直连 ghcr.io，失败后走国内加速镜像站，
# 拉取成功后统一重命名为官方镜像名，保证 docker-compose.yml 保持官方原始配置。
pull_corvus_image() {
    local target="${CORVUS_IMAGE}"
    local path="${CORVUS_IMAGE_PATH}"
    local -a mirrors=()
    local mirror=""
    local i=""

    if docker image inspect "${target}" >/dev/null 2>&1; then
        log_ok "本地已存在镜像 ${target}，跳过拉取"
        return 0
    fi

    for i in 1 2; do
        log_info "尝试直连 ghcr.io 拉取镜像（第 ${i}/2 次）"
        if docker pull "${target}"; then
            log_ok "镜像拉取成功（直连 ghcr.io）"
            return 0
        fi
        sleep_fractional 2
    done

    read -r -a mirrors <<< "${CORVUS_MIRRORS:-${DEFAULT_GHCR_MIRRORS}}"
    log_warn "直连 ghcr.io 失败，切换到国内加速镜像站"
    for mirror in "${mirrors[@]}"; do
        [ -z "${mirror}" ] && continue
        log_info "尝试镜像站：${mirror}"
        if docker pull "${mirror}/${path}"; then
            if docker tag "${mirror}/${path}" "${target}" >/dev/null 2>&1; then
                log_ok "已通过 ${mirror} 拉取，并重命名为 ${target}（compose 无需改动）"
                return 0
            fi
            log_error "镜像已拉取，但重命名 ${target} 失败"
            return 1
        fi
        log_warn "镜像站 ${mirror} 拉取失败，继续尝试下一个"
    done

    log_error "所有镜像源均拉取失败，可任选一种方式解决后重跑本脚本："
    log_error "  1. 手动拉取并重命名：docker pull ${mirrors[0]}/${path} && docker tag ${mirrors[0]}/${path} ${target}"
    log_error "  2. 宿主机配代理：export HTTPS_PROXY=http://<代理IP>:<端口> 后再执行"
    log_error "  3. 配 Docker 镜像加速：/etc/docker/daemon.json 增加 registry-mirrors 后重启 docker"
    return 1
}

deploy_app() {
    local COMPOSE_DIR=""
    local ADMIN_PORT=""
    local HTTP_PORT=""
    local HTTPS_PORT=""
    local PORTS_BLOCK=""
    local LOCAL_IP=""
    local TOKEN=""
    local arg=""
    local -a port_args=()

    root_use || return 1
    clear
    echo -e "${gl_zi}>>> ${DEFAULT_TITLE}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    echo -e "${gl_bai}开源 Web 安全网关（Apache 2.0）：反向代理 + WAF + 自动封禁 + 限流 + 流量监控${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    docker_check_env

    # 传参解析：数字按顺序作为[管理端口] [HTTP端口] [HTTPS端口]，非数字作为部署目录
    for arg in "$@"; do
        if [[ "$arg" =~ ^[0-9]+$ ]]; then
            port_args+=("${arg}")
        else
            COMPOSE_DIR="${arg}"
        fi
    done
    ADMIN_PORT="${port_args[0]:-}"
    HTTP_PORT="${port_args[1]:-}"
    HTTPS_PORT="${port_args[2]:-}"

    if [ -z "${COMPOSE_DIR}" ]; then
        read -r -e -p "${gl_bai}请输入 docker-compose 存放路径（回车默认：${gl_huang}${DEFAULT_COMPOSE_DIR}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_dir
        COMPOSE_DIR=${input_dir:-$DEFAULT_COMPOSE_DIR}
    fi
    [ "${COMPOSE_DIR}" = "0" ] && { exit_script; return 1; }

    log_info "部署目录：${COMPOSE_DIR}"
    mkdir -p "${COMPOSE_DIR}" || { log_error "目录创建失败"; break_end; return 1; }
    cd "${COMPOSE_DIR}" || { log_error "进入目录失败"; break_end; return 1; }

    if [ -z "${ADMIN_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入管理面板端口（回车默认：${gl_huang}${DEFAULT_ADMIN_PORT}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_admin
        ADMIN_PORT=${input_admin:-$DEFAULT_ADMIN_PORT}
        [ "${ADMIN_PORT}" = "0" ] && { log_warn "已取消部署"; rm -rf "${COMPOSE_DIR}"; return 1; }
    fi

    if [ -z "${HTTP_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入网关 HTTP 端口（回车默认：${gl_huang}${DEFAULT_HTTP_PORT}${gl_bai}，${gl_hong}0${gl_bai} 表示不映射)：" input_http
        HTTP_PORT=${input_http:-$DEFAULT_HTTP_PORT}
    fi
    [ "${HTTP_PORT}" = "0" ] && HTTP_PORT=""

    if [ -z "${HTTPS_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入网关 HTTPS 端口（回车默认：${gl_huang}${DEFAULT_HTTPS_PORT}${gl_bai}，${gl_hong}0${gl_bai} 表示不映射)：" input_https
        HTTPS_PORT=${input_https:-$DEFAULT_HTTPS_PORT}
    fi
    [ "${HTTPS_PORT}" = "0" ] && HTTPS_PORT=""

    pick_free_port "${ADMIN_PORT}" "管理面板" || { break_end; return 1; }
    ADMIN_PORT="${PORT_OUT}"
    if [ -n "${HTTP_PORT}" ]; then
        pick_free_port "${HTTP_PORT}" "网关 HTTP " || { break_end; return 1; }
        HTTP_PORT="${PORT_OUT}"
    fi
    if [ -n "${HTTPS_PORT}" ]; then
        pick_free_port "${HTTPS_PORT}" "网关 HTTPS " || { break_end; return 1; }
        HTTPS_PORT="${PORT_OUT}"
    fi
    if [ "${ADMIN_PORT}" = "${HTTP_PORT}" ] || { [ -n "${HTTPS_PORT}" ] && [ "${ADMIN_PORT}" = "${HTTPS_PORT}" ]; }; then
        log_error "管理面板端口不能与网关入口端口相同"
        break_end
        return 1
    fi

    check_and_open_port "${ADMIN_PORT}"
    [ -n "${HTTP_PORT}" ] && check_and_open_port "${HTTP_PORT}"
    [ -n "${HTTPS_PORT}" ] && check_and_open_port "${HTTPS_PORT}"

    clean_old_container "${DEFAULT_CONTAINER_NAME}"
    mkdir -p data

    # ===== 写入 Corvus 原始配置的 docker-compose.yml（80/443/9443 + ./data:/data） =====
    PORTS_BLOCK="      - \"${ADMIN_PORT}:9443\""
    if [ -n "${HTTP_PORT}" ]; then
        PORTS_BLOCK="${PORTS_BLOCK}
      - \"${HTTP_PORT}:80\""
    fi
    if [ -n "${HTTPS_PORT}" ]; then
        PORTS_BLOCK="${PORTS_BLOCK}
      - \"${HTTPS_PORT}:443\""
    fi

    cat > docker-compose.yml << DOCKER_COMPOSE_EOF
services:
  corvus:
    container_name: ${DEFAULT_CONTAINER_NAME}
    image: ${CORVUS_IMAGE}
    restart: unless-stopped
    ports:
${PORTS_BLOCK}
    volumes:
      - ./data:/data
DOCKER_COMPOSE_EOF

    log_info "正在准备镜像（首次运行需拉取镜像，ghcr.io 直连失败会自动走国内镜像站）"
    if ! pull_corvus_image; then
        break_end
        return 1
    fi

    log_info "正在创建并启动容器"
    if docker_compose_run "docker-compose.yml" up -d; then
        log_ok "容器启动成功"
    else
        log_error "容器启动失败，可执行以下命令排查：docker compose -f ${COMPOSE_DIR}/docker-compose.yml logs --tail=100"
        break_end
        return 1
    fi

    if wait_container_running "${DEFAULT_CONTAINER_NAME}"; then
        log_ok "容器已进入运行状态"
    else
        log_warn "容器尚未进入运行状态，请执行 docker logs ${DEFAULT_CONTAINER_NAME} 查看原因"
    fi

    log_info "正在从日志中读取首次初始化令牌（setup_token）"
    TOKEN=$(get_setup_token "${DEFAULT_CONTAINER_NAME}" || true)

    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    docker-ps-cn "${DEFAULT_CONTAINER_NAME}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "${LOCAL_IP}" ] && LOCAL_IP="<主机IP>"

    if [ -n "${TOKEN}" ]; then
        log_ok "首次初始化令牌（setup_token）：${gl_lv}${TOKEN}${gl_bai}"
    else
        log_warn "暂未取到 setup_token，请稍后执行：${gl_huang}docker logs ${DEFAULT_CONTAINER_NAME} | grep setup_token${gl_bai}"
    fi
    log_info "管理面板：${gl_lv}https://${LOCAL_IP}:${ADMIN_PORT}${gl_bai}（HTTPS，首次访问输入令牌创建管理员账号）"
    if [ -n "${HTTP_PORT}" ]; then
        log_info "网关入口 HTTP：${gl_lv}http://${LOCAL_IP}:${HTTP_PORT}${gl_bai}"
    fi
    if [ -n "${HTTPS_PORT}" ]; then
        log_info "网关入口 HTTPS：${gl_lv}https://${LOCAL_IP}:${HTTPS_PORT}${gl_bai}"
    fi
    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}（配置与证书均写入 data/，注意备份）"
    log_info "升级命令：${gl_huang}cd ${COMPOSE_DIR} && docker compose pull && docker compose up -d${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

deploy_app "$@"
