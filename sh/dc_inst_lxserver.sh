#!/bin/bash
set -uo pipefail

# ====================== 【可自定义配置区】 在这里修改所有默认参数 ======================
# 项目标题
DEFAULT_TITLE="落雪音乐 LX Server 一键部署"

# 部署目录（不传参时的默认路径）
DEFAULT_COMPOSE_DIR="/vol1/1000/compose/lxserver"

# 默认访问端口（不传参时使用，映射容器内 9527）
DEFAULT_PORT="9527"

# 默认容器名称（可自定义）
DEFAULT_CONTAINER_NAME="lxserver"

# 镜像地址
DEFAULT_IMAGE="ghcr.nju.edu.cn/xcq0607/lxserver:latest"

# 容器内服务端口（与原始配置保持一致）
DEFAULT_CONTAINER_PORT="9527"

# 默认管理员密码与 Web 播放器密码（与原始配置保持一致）
DEFAULT_ADMIN_PASSWORD="password"
DEFAULT_WEBPLAYER_PASSWORD="password"
# ====================================================================================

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

log_info()  { echo -e "${gl_lan}[信息]${gl_bai} $*"; }
log_ok()    { echo -e "${gl_lv}[成功]${gl_bai} $*"; }
log_warn()  { echo -e "${gl_huang}[警告]${gl_bai} $*"; }
log_error() { echo -e "${gl_hong}[错误]${gl_bai} $*" >&2; }

break_end() {
    echo -e "${gl_lv}操作完成${gl_bai}"
    echo -e "${gl_bai}按任意键继续 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai} \c"
    read -r -n 1 -s -p ""
    echo ""
    clear
}

sleep_fractional() {
    local seconds=$1
    if sleep "$seconds" 2>/dev/null; then return 0; fi
    if command -v perl >/dev/null 2>&1; then perl -e "select(undef, undef, undef, $seconds)"; return 0; fi
    if command -v python3 >/dev/null 2>&1; then python3 -c "import time; time.sleep($seconds)"; return 0; fi
    if command -v python >/dev/null 2>&1; then python -c "import time; time.sleep($seconds)"; return 0; fi
    local int_seconds=$(echo "$seconds" | awk '{print int($1+0.999)}')
    sleep "$int_seconds"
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
    local dots=("${gl_hong}." "${gl_huang}." "${gl_lv}." "${gl_bufan}." "${gl_zi}.")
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

column_if_available() {
    if command -v column &> /dev/null; then
        column -t -s $'\t'
    else
        cat
    fi
}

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
    if ss -tuln 2>/dev/null | grep -q ":${PORT} "; then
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
    while ! check_port_available "$port"; do
        port=$((port + 1))
        if [ "$port" -gt $((start_port + 100)) ]; then
            echo ""
            return 1
        fi
    done
    echo "$port"
}

check_and_open_port() {
    local PORT="$1"
    [[ -z "$PORT" ]] && { log_error "未指定端口"; return 1; }

    log_info "检查端口 ${gl_huang}${PORT}${gl_bai} 是否放行 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if iptables -L INPUT -n 2>/dev/null | grep -qE "dpt:${PORT}[[:space:]]|dpt:${PORT}$" 2>/dev/null; then
        log_ok "端口 ${PORT} 已放行，无需操作"
        return 0
    fi

    log_warn "端口 ${gl_hong}${PORT}${gl_bai} 未放行，正在开放 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    iptables -I INPUT -p tcp --dport "${PORT}" -j ACCEPT 2>/dev/null
    iptables -I INPUT -p udp --dport "${PORT}" -j ACCEPT 2>/dev/null

    log_info "保存防火墙规则 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    local SAVED=0
    if command -v iptables-save >/dev/null 2>&1; then
        mkdir -p /etc/iptables 2>/dev/null
        iptables-save > /etc/iptables/rules.v4 2>/dev/null && SAVED=1
        command -v ip6tables-save >/dev/null 2>&1 && ip6tables-save > /etc/iptables/rules.v6 2>/dev/null
    fi
    if [ "$SAVED" -eq 0 ] && command -v netfilter-persistent >/dev/null 2>&1; then
        (timeout 5 netfilter-persistent save >/dev/null 2>&1) &
        local SAVE_PID=$!
        local WAIT=0
        while kill -0 "$SAVE_PID" 2>/dev/null && [ "$WAIT" -lt 6 ]; do sleep 1; WAIT=$((WAIT + 1)); done
        if kill -0 "$SAVE_PID" 2>/dev/null; then
            kill -9 "$SAVE_PID" 2>/dev/null
            log_warn "netfilter-persistent 保存超时，已跳过"
        else
            wait "$SAVE_PID" 2>/dev/null && SAVED=1
        fi
    fi
    [ "$SAVED" -eq 0 ] && log_warn "未能自动保存防火墙规则，重启后可能失效"
    log_ok "端口 ${gl_lv}${PORT}${gl_bai} 已开放"
}

docker_check_env() {
    if ! command -v docker &>/dev/null; then
        log_info "正在检查 Docker 运行环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        log_warn "Docker 未安装，即将自动安装 Docker 环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        bash <(curl -sSL gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_docker.sh)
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
        bash <(curl -sSL gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_compose.sh)
        if ! command -v docker-compose &>/dev/null && ! docker compose version &>/dev/null 2>&1; then
            log_error "Docker Compose 安装失败，请手动安装后重试！"
            sleep 1
            exit 1
        fi
        log_ok "Docker Compose 安装成功！"
    fi
}

docker_compose_cmd() {
    if command -v docker-compose &>/dev/null; then echo "docker-compose"; else echo "docker compose"; fi
}

clean_old_container() {
    local targets=("$@")
    for container_name in "${targets[@]}"; do
        if docker ps -a --filter "name=^/${container_name}$" --format "{{.Names}}" | grep -q "^${container_name}$"; then
            log_info "检测到容器 ${gl_huang}${container_name}${gl_bai}，正在停止并删除 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
            docker rm -f "${container_name}" >/dev/null 2>&1
            log_ok "容器 ${container_name} 清理完成"
        else
            log_ok "容器 ${container_name} 不存在，跳过"
        fi
    done
}

docker-ps-cn() {
    {
        local filter_name="$1"
        local docker_filter=""
        [ -n "$filter_name" ] && docker_filter="--filter name=${filter_name}"
        printf "%s%s\t%s\t%s\t%s\t%s\t%s%s\n" "$gl_hui" "容器ID" "名称" "状态" "端口" "创建时间" "镜像" "$reset"
        printf "%s%s\t%s\t%s\t%s\t%s\t%s%s\n" "$gl_hui" "----------" "----------" "----------" "----------" "----------" "----------" "$reset"
        docker ps ${docker_filter} --format "{{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}\t{{.RunningFor}}\t{{.Image}}" | \
        awk -v green="$gl_lv" -v yellow="$gl_huang" -v cyan="$gl_bufan" -v blue="$gl_lan" -v white="$gl_bai" -v reset="$reset" '
        BEGIN {FS="\t"; OFS="\t"}
        {
            id = substr($1, 1, 12)
            status = $3
            time = $5
            gsub(/ days ago/, "天前", time)
            gsub(/ day ago/, "天前", time)
            gsub(/ hours ago/, "小时前", time)
            gsub(/ hour ago/, "小时前", time)
            gsub(/ minutes ago/, "分钟前", time)
            gsub(/ minute ago/, "分钟前", time)
            gsub(/ seconds ago/, "秒前", time)
            gsub(/ second ago/, "秒前", time)
            gsub(/About /, "", time)
            print cyan id reset, green $2 reset, yellow status reset, blue $4 reset, white time reset, $6 reset
        }'
    } | column_if_available
}

# 转义 YAML 双引号字符串中的特殊字符，并避免 Compose 变量插值
yaml_escape() {
    local s="$1"
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//\$/\$\$}
    printf '%s' "$s"
}

deploy_lxserver() {
    root_use || exit_script
    clear
    echo -e "${gl_zi}>>> ${DEFAULT_TITLE}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    docker_check_env

    # 自动识别参数：数字=端口，非数字=部署目录（顺序不限）
    local COMPOSE_DIR="" HOST_PORT=""
    for arg in "$@"; do
        if [[ "$arg" =~ ^[0-9]+$ ]]; then
            HOST_PORT="$arg"
        else
            COMPOSE_DIR="$arg"
        fi
    done

    if [ -z "${COMPOSE_DIR}" ]; then
        read -r -e -p "${gl_bai}请输入 docker-compose 存放路径（回车默认：${gl_huang}${DEFAULT_COMPOSE_DIR}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_dir
        COMPOSE_DIR=${input_dir:-$DEFAULT_COMPOSE_DIR}
    else
        log_info "已通过传参指定部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    fi

    if [ "$COMPOSE_DIR" = "0" ]; then
        exit_script
        return 0
    fi

    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    mkdir -p "${COMPOSE_DIR}/server/cache" "${COMPOSE_DIR}/server/music" || { log_error "目录创建失败"; exit_animation; return 1; }
    cd "${COMPOSE_DIR}" || { log_error "进入目录失败"; exit_animation; return 1; }

    echo -e ""

    if [ -z "${HOST_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入映射端口（回车默认：${gl_huang}${DEFAULT_PORT}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_port
        HOST_PORT=${input_port:-$DEFAULT_PORT}
    else
        log_info "已通过传参指定端口：${gl_lv}${HOST_PORT}${gl_bai}"
    fi

    if [ "$HOST_PORT" = "0" ]; then
        exit_script
        return 0
    fi

    log_info "使用端口：${gl_lv}${HOST_PORT}:${DEFAULT_CONTAINER_PORT}${gl_bai}"
    echo -e ""

    read -r -e -p "${gl_bai}请设置管理员密码 ADMIN_PASSWORD（回车默认：${gl_huang}${DEFAULT_ADMIN_PASSWORD}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" ADMIN_PASSWORD
    ADMIN_PASSWORD=${ADMIN_PASSWORD:-$DEFAULT_ADMIN_PASSWORD}
    if [ "$ADMIN_PASSWORD" = "0" ]; then
        exit_script
        return 0
    fi
    log_info "管理员密码已设置"
    echo -e ""

    read -r -e -p "${gl_bai}请设置播放器密码 WEBPLAYER_PASSWORD（回车默认：${gl_huang}同上${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" WEBPLAYER_PASSWORD
    WEBPLAYER_PASSWORD=${WEBPLAYER_PASSWORD:-$ADMIN_PASSWORD}
    if [ "$WEBPLAYER_PASSWORD" = "0" ]; then
        exit_script
        return 0
    fi
    log_info "播放器密码已设置"

    if ! check_port_available "$HOST_PORT"; then
        log_warn "端口 ${gl_hong}${HOST_PORT}${gl_bai} 已被占用"
        NEW_PORT=$(get_free_port $((HOST_PORT + 1)))
        if [ -n "$NEW_PORT" ]; then
            log_info "自动分配新端口：${gl_lv}${NEW_PORT}${gl_bai}"
            HOST_PORT=$NEW_PORT
        else
            log_error "无法找到可用端口，请手动指定"
            break_end
            return 1
        fi
    fi

    check_and_open_port "$HOST_PORT"
    clean_old_container "${DEFAULT_CONTAINER_NAME}" "lx-sync-server"

    local ADMIN_SAFE WEBPLAYER_SAFE
    ADMIN_SAFE=$(yaml_escape "$ADMIN_PASSWORD")
    WEBPLAYER_SAFE=$(yaml_escape "$WEBPLAYER_PASSWORD")

    echo -e ""
    echo -e "${gl_huang}>>> 生成 ${gl_lv}docker-compose.yml${gl_huang} 文件 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    cat > docker-compose.yml << EOF
services:
   ${DEFAULT_CONTAINER_NAME}:
      image: ${DEFAULT_IMAGE}
      container_name: ${DEFAULT_CONTAINER_NAME}
      restart: unless-stopped
      ports:
         - "${HOST_PORT}:${DEFAULT_CONTAINER_PORT}"
      environment:
         NODE_ENV: production
         ENABLE_WEBPLAYER_AUTH: "true"
         ADMIN_PASSWORD: "${ADMIN_SAFE}"
         WEBPLAYER_PASSWORD: "${WEBPLAYER_SAFE}"
      volumes:
         - ./server:/server/data
         - ./server/cache:/server/cache
         - ./server/music:/server/music
EOF

    if [ -f "docker-compose.yml" ]; then
        log_ok "配置文件创建成功"
    else
        log_error "配置文件创建失败"
        exit_animation
        return 1
    fi

    echo -e ""
    echo -e "${gl_huang}>>> 尝试启动容器 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    local DCOM
    DCOM=$(docker_compose_cmd)
    if $DCOM pull && $DCOM up -d; then
        log_ok "容器启动成功"
    else
        log_error "镜像拉取或容器启动失败，请检查网络或查看日志"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi

    echo -e ""
    echo -e "${gl_huang}>>> 容器运行状态${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    docker-ps-cn "${DEFAULT_CONTAINER_NAME}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    local LOCAL_IP
    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    log_info "部署完成！"
    log_info "访问地址：${gl_lv}http://${LOCAL_IP}:${HOST_PORT}${gl_bai}"
    log_info "本地访问：${gl_lv}http://127.0.0.1:${HOST_PORT}${gl_bai}"
    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    log_info "管理员密码：${gl_lv}${ADMIN_PASSWORD}${gl_bai}"
    log_info "播放器密码：${gl_lv}${WEBPLAYER_PASSWORD}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

deploy_lxserver "$@"
