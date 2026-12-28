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

# ====================== 配置 ======================
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark/compose_bark.env}"
BARK_SCRIPT_LOCAL="${BARK_SCRIPT_LOCAL:-/usr/local/bin/compose_bark_inst.sh}"

BARK_CRON_MARK="# cmdbox-compose-bark-status"
BARK_CRON_SCHEDULE_DEFAULT="${BARK_CRON_SCHEDULE_DEFAULT:-0 8 * * *}"
BARK_CRON_LOG="${BARK_CRON_LOG:-/var/log/compose_bark_inst.log}" 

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

    local cfg_state server_show key_show icon_show dir_show script_show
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

    server_show="${BARK_SERVER:-(未设置)}"
    key_show="$(mask_secret "${BARK_KEY:-}")"
    icon_show="${BARK_ICON:-(未设置)}"
    dir_show="${COMPOSE_DIR:-(未设置)}"

    echo -e "${gl_zi}>>> 当前Bark通知状态${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    echo -e "${gl_bai}工作目录：${gl_huang}${dir_show}${gl_bai}"
    echo -e "${gl_bai}配置文件：${cfg_state} ${gl_hui}(${env_file})${gl_bai}"
    echo -e "${gl_bai}本地脚本：${script_show}"
    echo -e "${gl_bai}Bark服务：${gl_lan}${server_show}${gl_bai}"
    echo -e "${gl_bai}设备Key： ${gl_lan}${key_show}${gl_bai}"
    echo -e "${gl_bai}通知图标：${gl_lan}${icon_show}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
}

install_bark_notify() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 安装 Bark 通知${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    log_info "将创建本地脚本: ${BARK_SCRIPT_LOCAL}"
    log_info "配置文件路径: ${env_file}"
    echo

    if [[ -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本已存在: ${BARK_SCRIPT_LOCAL}"
        read -r -e -p "$(echo -e "${gl_huang}是否覆盖安装？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            log_info "已取消安装"
            echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
            break_end
            return 0
        fi
    fi

    mkdir -p "$(dirname "$BARK_SCRIPT_LOCAL")"
    cat > "$BARK_SCRIPT_LOCAL" <<'__CMDBOX_COMPOSE_BARK_INST__'
#!/usr/bin/env bash
# =============================================================================
# check-docker-status.sh
# 递归检查 Compose 目录下所有服务的容器状态，生成报告并通过 Bark 推送
# 用法: ./check-docker-status.sh [目录]
# 优先级: 位置参数 > 环境变量 > compose_bark.env > 交互输入
# 环境变量:
#   COMPOSE_DIR           扫描目录 (位置参数优先)
#   BARK_SERVER           Bark 服务器地址
#   BARK_KEY              Bark 设备 Key
#   BARK_ICON             通知图标 URL
#   BARK_ENV_FILE         配置文件路径 (默认 /root/.mobufan/bark/compose_bark.env)
# 配置文件: /root/.mobufan/bark/compose_bark.env  (BARK_SERVER / BARK_KEY / BARK_ICON / COMPOSE_DIR)
#           只有交互输入的值才会写入文件；环境变量/传参为临时覆盖
# 扫描范围: 指定目录的深度 1 和 2 (根目录直接文件 + 一级子目录)
# =============================================================================

set -uo pipefail

# ---------- 全局默认值（幂等赋值） ----------
BARK_SERVER_DEFAULT="${BARK_SERVER_DEFAULT:-https://api.day.app}"
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark/compose_bark.env}"
GROUP_NAME_DEFAULT="${GROUP_NAME_DEFAULT:-docker-status}"

# 结果回传变量（避免子 shell 丢失 local）
TARGET_DIR_RESULT=""
NEED_SAVE_COMPOSE_DIR=0

# ---------- 配置文件保存 ----------

# 保存 Bark 相关配置，保留文件中已有的 COMPOSE_DIR 行不变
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

# 只更新 COMPOSE_DIR 行，保留其他配置不变
save_compose_dir_only() {
    local val="$1" dir old_umask
    dir="$(dirname "$BARK_ENV_FILE")"
    mkdir -p "$dir"
    chmod 700 "$dir"
    old_umask=$(umask)
    umask 077
    if [[ -f "$BARK_ENV_FILE" ]]; then
        grep -v '^COMPOSE_DIR=' "$BARK_ENV_FILE" > "$BARK_ENV_FILE.tmp" 2>/dev/null || true
        printf 'COMPOSE_DIR=%q\n' "$val" >> "$BARK_ENV_FILE.tmp"
        mv "$BARK_ENV_FILE.tmp" "$BARK_ENV_FILE"
    else
        printf 'COMPOSE_DIR=%q\n' "$val" > "$BARK_ENV_FILE"
    fi
    umask "$old_umask"
    chmod 600 "$BARK_ENV_FILE"
}

# ---------- 解析扫描目录 ----------
# 优先级: 传参 > 当前 COMPOSE_DIR (已含环境变量覆盖) > 交互输入
# 结果: TARGET_DIR_RESULT=绝对路径; NEED_SAVE_COMPOSE_DIR=1 表示需要保存
resolve_target_dir() {
    local arg="${1:-}"
    local saved_dir="${COMPOSE_DIR:-}"
    NEED_SAVE_COMPOSE_DIR=0
    TARGET_DIR_RESULT=""

    # 1) 传参优先
    if [[ -n "$arg" ]]; then
        if [[ ! -d "$arg" ]]; then
            echo "错误: 目录不存在: $arg" >&2
            return 1
        fi
        TARGET_DIR_RESULT="$(cd "$arg" && pwd)"
        return 0
    fi

    # 2) 用当前 COMPOSE_DIR（来自环境变量或文件）
    if [[ -n "$saved_dir" && -d "$saved_dir" ]]; then
        local src="文件"
        [[ -n "${_env_compose_dir:-}" ]] && src="环境变量"
        echo "使用扫描目录: $saved_dir (来源: $src)" >&2
        TARGET_DIR_RESULT="$(cd "$saved_dir" && pwd)"
        return 0
    fi

    if [[ -n "$saved_dir" ]]; then
        echo "警告: 已配置的目录不存在: $saved_dir，需要重新指定" >&2
    fi

    # 3) 非交互失败
    if [[ ! -t 0 ]]; then
        echo "错误: 未提供目录且非交互环境，无法扫描" >&2
        return 1
    fi

    # 4) 交互输入
    {
        echo "=================================================="
        echo "请指定要扫描的 Compose 目录"
        echo "=================================================="
    } >&2
    while true; do
        local input
        read -rp "Compose 目录 (直接回车退出): " input
        if [[ -z "$input" ]]; then
            echo "未输入目录，退出。" >&2
            return 1
        fi
        if [[ -d "$input" ]]; then
            TARGET_DIR_RESULT="$(cd "$input" && pwd)"
            NEED_SAVE_COMPOSE_DIR=1
            return 0
        fi
        echo "目录不存在: $input，请重新输入。" >&2
    done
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

# 参数: 1=需要输入 server/key/icon; 0=只输入 icon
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

# ---------- 主逻辑 ----------

check_docker_status() {
    local BARK_ENV_FILE="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    local report_file="/tmp/docker-status-report-$$.txt"
    local group_name="$GROUP_NAME_DEFAULT"

    # 1) 保存调用者通过环境变量传入的值（优先级高于文件）
    local _env_bark_server="${BARK_SERVER:-}"
    local _env_bark_key="${BARK_KEY:-}"
    local _env_bark_icon="${BARK_ICON:-}"
    local _env_compose_dir="${COMPOSE_DIR:-}"

    # 2) 初始化变量
    local BARK_KEY="" BARK_SERVER="$BARK_SERVER_DEFAULT" BARK_ICON=""
    local COMPOSE_DIR=""
    local CONFIG_VALID=0 ICON_KEY_PRESENT=0 PUSH_ENABLED=0

    # 3) 加载文件
    if [[ -f "$BARK_ENV_FILE" ]]; then
        grep -q '^BARK_ICON=' "$BARK_ENV_FILE" && ICON_KEY_PRESENT=1
        if bash -n "$BARK_ENV_FILE" 2>/dev/null; then
            set -a
            # shellcheck disable=SC1090
            source "$BARK_ENV_FILE"
            set +a
            COMPOSE_DIR="${COMPOSE_DIR:-}"
        else
            echo "警告: $BARK_ENV_FILE 语法错误，已忽略" >&2
        fi
    else
        echo "提示: 配置文件不存在: $BARK_ENV_FILE"
    fi

    # 4) 环境变量覆盖（高于文件）
    [[ -n "$_env_bark_server" ]] && BARK_SERVER="$_env_bark_server"
    [[ -n "$_env_bark_key" ]]    && BARK_KEY="$_env_bark_key"
    [[ -n "$_env_bark_icon" ]]   && BARK_ICON="$_env_bark_icon"
    [[ -n "$_env_compose_dir" ]] && COMPOSE_DIR="$_env_compose_dir"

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

    # 7) 解析扫描目录（传参 > 环境变量 > 文件 > 交互）
    if ! resolve_target_dir "${1:-}"; then
        return 1
    fi
    local target_dir="$TARGET_DIR_RESULT"

    # 8) 交互输入的目录 → 保存到文件
    if [[ $NEED_SAVE_COMPOSE_DIR -eq 1 ]]; then
        save_compose_dir_only "$target_dir"
        echo "已保存 COMPOSE_DIR 到 $BARK_ENV_FILE (权限 600)"
    fi

    # 9) Bark icon 补充 / 首次配置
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

    local -a COMPOSE_CMD
    if docker compose version >/dev/null 2>&1; then
        COMPOSE_CMD=(docker compose)
    elif command -v docker-compose >/dev/null 2>&1; then
        COMPOSE_CMD=(docker-compose)
    else
        echo "错误: 未找到 docker compose 或 docker-compose" >&2
        return 1
    fi

    echo "扫描目录: $target_dir"
    echo "Compose 命令: ${COMPOSE_CMD[*]}"
    echo

    # ---------- 查找 Compose 文件 (深度 1-2) ----------
    local -a COMPOSE_FILES
    mapfile -t COMPOSE_FILES < <(
        find "$target_dir" -mindepth 1 -maxdepth 2 -type f \( \
            -name 'docker-compose.yml' -o -name 'docker-compose.yaml' -o \
            -name 'compose.yml' -o -name 'compose.yaml' \
        \) 2>/dev/null | sort
    )

    if [[ ${#COMPOSE_FILES[@]} -eq 0 ]]; then
        echo "在 $target_dir 下 (深度 1-2) 未发现任何 Compose 文件。"
        return 0
    fi

    echo "发现 ${#COMPOSE_FILES[@]} 个 Compose 文件 (深度 1-2)"
    echo

    # ---------- 报告初始化 ----------
    {
        echo "Docker Compose 状态报告"
        echo "生成时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "扫描目录: $target_dir"
        echo "Compose 命令: ${COMPOSE_CMD[*]}"
        echo "扫描深度: 1-2"
        echo "=================================================="
        echo
    } > "$report_file"

    local total_services=0 running_count=0 stopped_count=0
    local unhealthy_count=0 restarting_count=0 missing_count=0

    local compose_file project_dir project_name
    for compose_file in "${COMPOSE_FILES[@]}"; do
        project_dir="$(dirname "$compose_file")"
        project_name="$(basename "$project_dir")"
        [[ "$project_dir" == "$target_dir" ]] && project_name="$(basename "$target_dir")"

        echo "处理: $project_name"
        {
            echo "--------------------------------------------------"
            echo "项目: $project_name"
            echo "路径: $project_dir"
            echo "文件: $compose_file"
            echo "--------------------------------------------------"
        } >> "$report_file"

        local err_file="/tmp/compose-err-$$.txt"
        local services compose_err
        services=$(cd "$project_dir" && "${COMPOSE_CMD[@]}" -f "$compose_file" config --services 2>"$err_file")
        compose_err=$(cat "$err_file" 2>/dev/null)
        rm -f "$err_file"

        if [[ -z "$services" ]]; then
            {
                echo "  ⚠ 未解析到服务。"
                if [[ -n "$compose_err" ]]; then
                    echo "  Compose 错误信息:"
                    echo "$compose_err" | sed 's/^/    /'
                else
                    echo "  (该文件可能为空，或服务定义在 profiles 中未被激活)"
                fi
            } >> "$report_file"
            echo >> "$report_file"
            continue
        fi

        local service container_id container_name state health restart_count state_raw health_display
        while IFS= read -r service; do
            [[ -z "$service" ]] && continue
            ((total_services++))

            container_id=$(cd "$project_dir" && "${COMPOSE_CMD[@]}" -f "$compose_file" ps -q "$service" 2>/dev/null | head -n 1)

            if [[ -z "$container_id" ]]; then
                ((missing_count++))
                printf "  %-24s | %-14s | %-12s | %-6s | %s\n" \
                    "$service" "NOT CREATED" "-" "-" "-" >> "$report_file"
                continue
            fi

            container_name=$(docker inspect --format='{{.Name}}' "$container_id" 2>/dev/null | sed 's|^/||')
            state_raw=$(docker inspect --format='{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}|{{.RestartCount}}' "$container_id" 2>/dev/null)
            IFS='|' read -r state health restart_count <<< "$state_raw"

            case "$state" in
                running)    ((running_count++)); [[ "$health" == "unhealthy" ]] && ((unhealthy_count++)) ;;
                restarting) ((restarting_count++)); ((stopped_count++)) ;;
                *)          ((stopped_count++)) ;;
            esac

            health_display="$health"
            [[ "$health" == "none" ]] && health_display="(未配置)"
            [[ "$health" == "unhealthy" ]] && health_display="UNHEALTHY"

            printf "  %-24s | %-14s | %-12s | %-6s | 重启:%s\n" \
                "$service" "$state" "$health_display" "$container_name" "$restart_count" >> "$report_file"
        done <<< "$services"
        echo >> "$report_file"
    done

    # ---------- 汇总 ----------
    {
        echo "=================================================="
        echo "汇总"
        echo "=================================================="
        echo "总服务数:       $total_services"
        echo "运行中:         $running_count"
        echo "停止/异常:      $stopped_count"
        echo "不健康:         $unhealthy_count"
        echo "重启中:         $restarting_count"
        echo "未创建容器:     $missing_count"
        echo
        echo "报告结束"
    } >> "$report_file"

    cat "$report_file"

    # ---------- 推送 ----------
    if [[ $PUSH_ENABLED -eq 1 ]]; then
        local push_title push_body
        if [[ $unhealthy_count -gt 0 || $stopped_count -gt 0 || $restarting_count -gt 0 || $missing_count -gt 0 ]]; then
            push_title="⚠️ Docker 状态异常"
        else
            push_title="✅ Docker 状态正常"
        fi

        push_body=$(printf "容器目录: %s\n服务总计: %d\n运行状态: %d\n停止状态: %d\n不健康: %d\n未创建: %d\n\n详细报告: %s" \
            "$target_dir" "$total_services" "$running_count" "$stopped_count" "$unhealthy_count" "$missing_count" "$report_file")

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
    check_docker_status "$@"
    exit $?
fi
__CMDBOX_COMPOSE_BARK_INST__

    if ! bash -n "$BARK_SCRIPT_LOCAL" 2>/dev/null; then
        log_error "生成的脚本语法检查失败，请检查"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
        log_info "可稍后执行: bash ${BARK_SCRIPT_LOCAL} [目录]"
    fi

    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

uninstall_bark_notify() {
    clear
    echo -e "${gl_zi}>>> 卸载 Bark 通知${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    if [[ ! -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本未安装: ${BARK_SCRIPT_LOCAL}"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    log_warn "将删除本地脚本: ${BARK_SCRIPT_LOCAL}"
    log_info "配置文件不会被删除（如需删除请使用菜单 4）"
    read -r -e -p "$(echo -e "${gl_hong}确认卸载？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消卸载"
        break_end
        return 0
    fi

    rm -f "$BARK_SCRIPT_LOCAL"
    log_ok "已删除本地脚本: ${BARK_SCRIPT_LOCAL}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

edit_bark_config() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 编辑配置文件${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    mkdir -p "$(dirname "$env_file")"
    chmod 700 "$(dirname "$env_file")" 2>/dev/null || true
    if [[ ! -f "$env_file" ]]; then
        log_warn "配置文件不存在，将创建新文件: ${env_file}"
        cat > "$env_file" <<'EOF'
# Bark 通知配置（compose_bark 专用）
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
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

delete_bark_config() {
    local env_file="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
    clear
    echo -e "${gl_zi}>>> 删除配置文件${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    if [[ ! -f "$env_file" ]]; then
        log_warn "配置文件不存在: ${env_file}"
        break_end
        return 0
    fi

    log_warn "将删除配置文件: ${env_file}"
    log_info "删除后将无法使用已保存的 Bark 配置与默认扫描目录"
    read -r -e -p "$(echo -e "${gl_hong}确认删除？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消删除"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    rm -f "$env_file"
    log_ok "已删除配置文件: ${env_file}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    if [[ ! -f "$BARK_SCRIPT_LOCAL" ]]; then
        log_warn "本地脚本未安装: ${BARK_SCRIPT_LOCAL}"
        log_info "请先选择菜单 1 安装 Bark 通知脚本"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    if ! command -v crontab >/dev/null 2>&1; then
        log_error "未找到 crontab 命令，请先安装 cron/cronie 服务"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
            echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
            break_end
            return 0
        fi
    fi

    local schedule
    read -r -e -p "$(echo -e "${gl_bai}请输入 cron 表达式 (${gl_huang}默认: ${BARK_CRON_SCHEDULE_DEFAULT}${gl_bai}): ")" schedule
    schedule="${schedule:-$BARK_CRON_SCHEDULE_DEFAULT}"
    if [[ -z "$schedule" ]]; then
        log_error "cron 表达式不能为空"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi

    local cron_cmd cron_line tmp
    cron_cmd="bash ${BARK_SCRIPT_LOCAL} >> ${BARK_CRON_LOG} 2>&1"
    cron_line="${schedule} ${cron_cmd} ${BARK_CRON_MARK}"

    tmp="$(mktemp /tmp/compose_bark_cron.XXXXXX)"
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
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

delete_bark_cron() {
    clear
    echo -e "${gl_zi}>>> 删除计划任务${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"

    if ! command -v crontab >/dev/null 2>&1; then
        log_error "未找到 crontab 命令"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 1
    fi

    local existing
    existing="$(get_bark_cron_line)"
    if [[ -z "$existing" ]]; then
        log_warn "未找到 Bark 计划任务"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    log_info "当前任务："
    echo -e "  ${gl_hui}${existing}${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    read -r -e -p "$(echo -e "${gl_hong}确认删除该计划任务？(${gl_lv}y${gl_bai}/${gl_hong}N${gl_bai}): ")" confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "已取消删除"
        echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
        break_end
        return 0
    fi

    local tmp
    tmp="$(mktemp /tmp/compose_bark_cron.XXXXXX)"
    crontab -l 2>/dev/null | grep -vF "$BARK_CRON_MARK" > "$tmp" || true
    if crontab "$tmp"; then
        rm -f "$tmp"
        log_ok "计划任务已删除"
    else
        rm -f "$tmp"
        log_error "删除计划任务失败"
    fi
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    echo
    echo -e "${gl_zi}>>> Bark通知管理${gl_bai}"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    echo -e "${gl_lv}1.${gl_bai} 安装Bark通知  ${gl_lv}2.${gl_bai} 卸载Bark通知"
    echo -e "${gl_lv}3.${gl_bai} 编辑配置文件  ${gl_lv}4.${gl_bai} 删除配置文件"
    echo -e "${gl_lv}5.${gl_bai} 添加计划任务  ${gl_lv}6.${gl_bai} 删除计划任务"
    echo -e "${gl_lv}7.${gl_bai} 测试Bark通知"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    echo -e "${gl_hong}0.${gl_bai} 退出脚本"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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
