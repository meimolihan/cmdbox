#!/bin/bash
set -uo pipefail

# ====================== 【可自定义配置区】 在这里修改所有默认参数 ======================
# 项目标题
DEFAULT_TITLE="Nginx UI 可视化管理面板 一键部署"

# 部署目录（不传参时的默认路径）
DEFAULT_COMPOSE_DIR="/vol1/1000/compose/nginx-ui"

# 默认 HTTP 面板端口（不传参时使用）
DEFAULT_HTTP_PORT="8880"

# 默认 HTTPS 端口（不传参时使用）
DEFAULT_HTTPS_PORT="8443"

# 默认容器名称（可自定义）
DEFAULT_CONTAINER_NAME="nginx-ui"

# 默认镜像
DEFAULT_IMAGE="uozi/nginx-ui:latest"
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

# 免确认开关：传 -y / --yes 时置 1，同名容器清理不再逐项询问
SKIP_CONFIRM=0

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
    ss -tuln 2>/dev/null | grep -q ":${PORT} " && return 1
    netstat -tuln 2>/dev/null | grep -q ":${PORT} " && return 1
    return 0
}

get_free_port() {
    local start_port=$1
    local port=$start_port
    while ! check_port_available "$port"; do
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
    log_info "检查端口 ${gl_huang}${PORT}${gl_bai} 是否放行 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if iptables -L INPUT -n 2>/dev/null | grep -qE "dpt:${PORT}[[:space:]]|dpt:${PORT}$"; then
        log_ok "端口 ${PORT} 已放行，无需操作"
        return 0
    fi
    log_warn "端口 ${gl_hong}${PORT}${gl_bai} 未放行，正在开放 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    iptables -I INPUT -p tcp --dport "${PORT}" -j ACCEPT 2>/dev/null
    log_info "保存防火墙规则 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if command -v iptables-save >/dev/null 2>&1; then
        mkdir -p /etc/iptables 2>/dev/null
        iptables-save > /etc/iptables/rules.v4 2>/dev/null && log_ok "IPv4 规则已保存到 /etc/iptables/rules.v4"
    fi
    log_ok "端口 ${gl_lv}${PORT}${gl_bai} 已开放"
}

docker_check_env() {
    if ! command -v docker &>/dev/null; then
        log_info "正在检查 Docker 运行环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        log_warn "Docker 未安装，即将自动安装 Docker 环境"
        bash <(curl -sSL https://gitee.com/meimolihan/cmdbox/raw/master/sh/lx_install_docker.sh)
        if ! command -v docker &>/dev/null; then
            log_error "Docker 安装失败，请手动安装后重试！"
            sleep 1
            exit 1
        fi
        log_ok "Docker 安装成功！"
    fi
    if ! command -v docker-compose &>/dev/null && ! docker compose version &>/dev/null 2>&1; then
        log_info "正在检查 Docker Compose 环境 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
        log_warn "Docker Compose 未安装，即将自动安装"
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
    echo -e "${gl_huang}>>> 清理同名容器（目标：${targets[*]}）${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    for container_name in "${targets[@]}"; do
        if ! docker ps -a --filter "name=^/${container_name}$" --format "{{.Names}}" | grep -q "^${container_name}$"; then
            log_ok "容器 ${container_name} 不存在，跳过"
            continue
        fi
        log_warn "检测到同名容器 ${gl_huang}${container_name}${gl_bai}"
        if [ "${SKIP_CONFIRM}" != "1" ]; then
            read -r -e -p "${gl_bai}是否停止并删除该容器？（${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}，回车默认 N）：" confirm_rm
            if [[ ! "${confirm_rm}" =~ ^[Yy]$ ]]; then
                log_info "已跳过容器清理，稍后由 compose 覆盖同名容器"
                continue
            fi
        fi
        docker rm -f "${container_name}" >/dev/null 2>&1
        log_ok "容器 ${container_name} 清理完成"
    done
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
}

deploy_app() {
    local COMPOSE_DIR=""
    local HTTP_PORT=""
    local HTTPS_PORT=""
    local NEW_PORT=""

    root_use || return 1
    clear
    echo -e "${gl_zi}>>> ${DEFAULT_TITLE}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    docker_check_env

    # 传参解析：数字依次作为 HTTP / HTTPS 端口，其余作为部署目录，-y 免确认
    for arg in "$@"; do
        case "$arg" in
            -y|--yes)
                SKIP_CONFIRM=1
                ;;
            *)
                if [[ "$arg" =~ ^[0-9]+$ ]]; then
                    if [ -z "${HTTP_PORT}" ]; then
                        HTTP_PORT="$arg"
                    elif [ -z "${HTTPS_PORT}" ]; then
                        HTTPS_PORT="$arg"
                    fi
                else
                    COMPOSE_DIR="$arg"
                fi
                ;;
        esac
    done

    if [ -z "${COMPOSE_DIR}" ]; then
        read -r -e -p "${gl_bai}请输入 docker-compose 存放路径（回车默认：${gl_huang}${DEFAULT_COMPOSE_DIR}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_dir
        COMPOSE_DIR=${input_dir:-$DEFAULT_COMPOSE_DIR}
    fi
    [ "${COMPOSE_DIR}" = "0" ] && { exit_script; return 1; }

    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    mkdir -p "${COMPOSE_DIR}" || { log_error "目录创建失败"; break_end; return 1; }
    cd "${COMPOSE_DIR}" || { log_error "进入目录失败"; break_end; return 1; }

    if [ -z "${HTTP_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入 HTTP 面板端口（回车默认：${gl_huang}${DEFAULT_HTTP_PORT}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_port
        HTTP_PORT=${input_port:-$DEFAULT_HTTP_PORT}
    fi
    [ "${HTTP_PORT}" = "0" ] && { exit_script; return 1; }

    if ! check_port_available "$HTTP_PORT"; then
        log_warn "端口 ${gl_hong}${HTTP_PORT}${gl_bai} 已被占用"
        NEW_PORT=$(get_free_port $((HTTP_PORT + 1)))
        if [ -n "${NEW_PORT}" ]; then
            log_info "自动分配新 HTTP 端口：${gl_lv}${NEW_PORT}${gl_bai}"
            HTTP_PORT=$NEW_PORT
        else
            log_error "无法找到可用端口，请手动指定"
            break_end
            return 1
        fi
    fi
    check_and_open_port "${HTTP_PORT}"

    if [ -z "${HTTPS_PORT}" ]; then
        read -r -e -p "${gl_bai}请输入 HTTPS 端口（回车默认：${gl_huang}${DEFAULT_HTTPS_PORT}${gl_bai}）(${gl_hong}0${gl_bai} 退出安装)：" input_port
        HTTPS_PORT=${input_port:-$DEFAULT_HTTPS_PORT}
    fi
    [ "${HTTPS_PORT}" = "0" ] && { exit_script; return 1; }

    if [ "${HTTPS_PORT}" = "${HTTP_PORT}" ]; then
        log_error "HTTP 与 HTTPS 端口不能相同，请重新运行脚本"
        break_end
        return 1
    fi

    if ! check_port_available "$HTTPS_PORT"; then
        log_warn "端口 ${gl_hong}${HTTPS_PORT}${gl_bai} 已被占用"
        NEW_PORT=$(get_free_port $((HTTPS_PORT + 1)))
        if [ -n "${NEW_PORT}" ]; then
            log_info "自动分配新 HTTPS 端口：${gl_lv}${NEW_PORT}${gl_bai}"
            HTTPS_PORT=$NEW_PORT
        else
            log_error "无法找到可用端口，请手动指定"
            break_end
            return 1
        fi
    fi
    check_and_open_port "${HTTPS_PORT}"

    clean_old_container "${DEFAULT_CONTAINER_NAME}"

    mkdir -p nginx nginx-ui www

    cat > docker-compose.yml << COMPOSE_EOF
services:
  nginx-ui:
    stdin_open: true
    tty: true
    container_name: ${DEFAULT_CONTAINER_NAME}
    image: ${DEFAULT_IMAGE}
    restart: always
    ports:
      - "${HTTP_PORT}:80"
      - "${HTTPS_PORT}:443"
    environment:
      - TZ=Asia/Shanghai
    volumes:
      - ./nginx:/etc/nginx
      - ./nginx-ui:/etc/nginx-ui
      - ./www:/var/www
      - /var/run/docker.sock:/var/run/docker.sock
COMPOSE_EOF

    log_info "已生成 docker-compose.yml，开始拉取镜像并启动 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}"
    if docker_compose_run docker-compose.yml up -d; then
        log_ok "容器启动成功"
    else
        log_error "容器启动失败，请执行 docker logs ${DEFAULT_CONTAINER_NAME} 查看原因"
        break_end
        return 1
    fi

    echo -e ""
    echo -e "${gl_huang}>>> 容器运行状态${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    docker ps --filter "name=${DEFAULT_CONTAINER_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "${LOCAL_IP}" ] && LOCAL_IP="服务器IP"
    echo -e ""
    log_info "部署完成！"
    log_info "管理面板地址：${gl_lv}http://${LOCAL_IP}:${HTTP_PORT}${gl_bai}"
    log_info "首次安装入口：${gl_lv}http://${LOCAL_IP}:${HTTP_PORT}/install${gl_bai}"
    log_info "站点 HTTPS 端口：${gl_lv}https://${LOCAL_IP}:${HTTPS_PORT}${gl_bai}"
    log_info "部署目录：${gl_huang}${COMPOSE_DIR}${gl_bai}"
    log_warn "容器内 Nginx 监听 80/443 并接管访问；已挂载 docker.sock（等同宿主机 root 权限），请勿将面板直接暴露到公网"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

deploy_app "$@"
