#!/bin/bash
set -uo pipefail


DEFAULT_UUID="8dbca632-f563-48e3-b24f-60db628ccbc0"
DEFAULT_COMPOSE_DIR="/vol1/1000/compose/fan-video"
DEFAULT_MOUNT_POINT="/vol2/1000/mydisk/Video"


WAIT_AFTER_UMOUNT=5
WAIT_AFTER_MOUNT=2
WAIT_CONTAINER_STOP=15
WAIT_CONTAINER_CHECK_INTERVAL=1


UUID=""
COMPOSE_DIR=""
MOUNT_POINT="$DEFAULT_MOUNT_POINT"
RUN_COMPOSE=0
COMPOSE_FILE=""
SKIP_DOCKER=0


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


sleep_fractional() {
    local seconds=$1
    if sleep "$seconds" 2>/dev/null; then return 0; fi
    if command -v perl >/dev/null 2>&1; then perl -e "select(undef, undef, undef, $seconds)"; return 0; fi
    if command -v python3 >/dev/null 2>&1; then python3 -c "import time; time.sleep($seconds)"; return 0; fi
    if command -v python >/dev/null 2>&1; then python -c "import time; time.sleep($seconds)"; return 0; fi
    local int_seconds=$(echo "$seconds" | awk '{print int($1+0.999)}')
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


list_beautify_linux_disk_uuid() {
    local filter="${1:-}"
    {
        printf "%s%s\t%s\t%s%s\n" "$gl_hui" "设备名" "UUID" "挂载点" "$reset"
        printf "%s%s\t%s\t%s%s\n" "$gl_hui" "------" "------------------------------------" "--------" "$reset"


        if [[ -n "$filter" ]]; then
            data=$(lsblk -o NAME,UUID,MOUNTPOINT -l | grep -E "^${filter}\s" || true)
        else
            data=$(lsblk -o NAME,UUID,MOUNTPOINT -l | tail -n +2)
        fi


        if [ -z "$data" ]; then
            printf "%s%s\t%s\t%s%s\n" "$gl_huang" "(无匹配数据)" "(无数据)" "(无数据)" "$reset"
        else
            echo "$data" | awk -v dev_color="$gl_lan" \
                                -v uuid_color="$gl_bufan" \
                                -v mount_color="$gl_lv" \
                                -v empty_color="$gl_hong" \
                                -v reset="$reset" '
            BEGIN {
                FS="[[:space:]]+";
                OFS="\t"
            }
            {
                dev = $1
                uuid = $2
                mp = ""
                for (i=3; i<=NF; i++) {
                    if (mp == "") mp = $i; else mp = mp " " $i
                }


                if (uuid == "") uuid = empty_color "(空)" reset;
                else uuid = uuid_color uuid reset;


                if (mp == "") mp = empty_color "(未挂载)" reset;
                else mp = mount_color mp reset;


                print dev_color dev reset, uuid, mp
            }'
        fi
    } | column_if_available
}


list_beautify_all() {
    local arg="${1:-}"
    if [[ -n "$arg" ]]; then
        echo -e "${gl_zi}>>> Linux磁盘 & UUID 列表（过滤：${arg}）${gl_bai}"
    else
        echo -e "${gl_zi}>>> Linux磁盘 & UUID 列表${gl_bai}"
    fi
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    list_beautify_linux_disk_uuid "$arg"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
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


docker_compose_container_ids() {
    local yml_file="$1"
    local out ret


    if command -v docker-compose &>/dev/null; then
        out=$(docker-compose -f "$yml_file" ps -q 2>&1)
        ret=$?
    elif docker compose version &>/dev/null 2>&1; then
        out=$(docker compose -f "$yml_file" ps -q 2>&1)
        ret=$?
    else
        log_error "未找到 docker-compose / docker compose 命令"
        return 1
    fi


    if [[ "$ret" -ne 0 ]]; then
        echo "$out" >&2
        return 1
    fi


    printf '%s\n' "$out"
}


compose_has_running_container() {
    local yml_file="$1"
    local container_ids
    local id
    local state


    container_ids="$(docker_compose_container_ids "$yml_file")" || return 2
    [[ -z "$container_ids" ]] && return 1


    while IFS= read -r id; do
        [[ -z "$id" ]] && continue


        state="$(docker inspect -f '{{.State.Running}}' "$id" 2>/dev/null || echo "false")"
        if [[ "$state" == "true" ]]; then
            return 0
        fi
    done <<<"$container_ids"


    return 1
}


wait_compose_stopped() {
    local yml_file="$1"
    local elapsed=0
    local check_result


    log_info "等待 Compose 容器完全退出，最多等待 ${WAIT_CONTAINER_STOP} 秒"


    while (( elapsed < WAIT_CONTAINER_STOP )); do
        compose_has_running_container "$yml_file"
        check_result=$?


        if [[ "$check_result" -eq 2 ]]; then
            log_warn "无法查询容器状态，稍后重试"
            sleep "$WAIT_CONTAINER_CHECK_INTERVAL"
            elapsed=$((elapsed + WAIT_CONTAINER_CHECK_INTERVAL))
            continue
        fi


        if [[ "$check_result" -eq 1 ]]; then
            log_ok "Compose 容器已全部停止"
            return 0
        fi


        printf '%s\r等待容器退出 %ss/%ss' "${gl_huang}" "$elapsed" "$WAIT_CONTAINER_STOP"
        sleep "$WAIT_CONTAINER_CHECK_INTERVAL"
        elapsed=$((elapsed + WAIT_CONTAINER_CHECK_INTERVAL))
    done


    echo
    log_error "等待容器停止超时，仍有容器运行"
    docker_compose_run "$yml_file" ps || true
    return 1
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


usage() {
    cat <<EOF
用法：
  $0 [-u UUID] [-d 挂载点] [-c Compose路径] [--skip-docker]
  $0 [UUID] [挂载点] [Compose路径]
  $0


选项：
  -u, --uuid <UUID>          指定磁盘 UUID
  -d, --mount-dir <路径>     指定挂载目录
  -c, --compose <路径>       指定 Compose 目录或 docker-compose.yml
      --skip-docker          不停止/启动 Compose，只执行磁盘操作
  -h, --help                 显示帮助


说明：
  无参数：进入交互式输入模式；任意输入步骤输入 0 可返回
  正常流程：先停止 Compose，确认容器退出后卸载/挂载，再启动 Compose
  只传 UUID：仅执行卸载、挂载和状态检查
  选项、位置参数和参数顺序均可互换
  使用 -c 且值为空时，不操作 Docker Compose


示例：
  $0
  $0 -u $DEFAULT_UUID
  $0 -u $DEFAULT_UUID -d $DEFAULT_MOUNT_POINT -c $DEFAULT_COMPOSE_DIR
  $0 -c $DEFAULT_COMPOSE_DIR -d $DEFAULT_MOUNT_POINT -u $DEFAULT_UUID
  $0 -u=$DEFAULT_UUID -d=$DEFAULT_MOUNT_POINT -c=$DEFAULT_COMPOSE_DIR
  $0 --skip-docker -u $DEFAULT_UUID -d $DEFAULT_MOUNT_POINT
  $0 $DEFAULT_UUID $DEFAULT_MOUNT_POINT $DEFAULT_COMPOSE_DIR
EOF
}


is_uuid() {
    [[ "$1" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}


is_path() {
    [[ "$1" == /* ]]
}


trim_space() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}


set_option_value() {
    local option="$1"
    local value="$2"


    case "$option" in
        u|uuid)
            UUID="$value"
            ;;
        d|mount-dir|mountpoint|mount-point)
            MOUNT_POINT="$value"
            ;;
        c|compose|compose-dir|compose-file)
            COMPOSE_DIR="$value"
            ;;
        *)
            log_error "未知选项：-$option"
            usage
            exit 1
            ;;
    esac
}


parse_args() {
    local arg
    local input_uuid
    local input_compose
    local input_mount
    local positional_count=0
    local parse_interactive=0
    local value_option=""
    local option_name=""
    local option_value=""


    while [[ $# -gt 0 ]]; do
        arg="$1"
        shift


        if [[ -n "$value_option" ]]; then
            set_option_value "$value_option" "$arg"
            value_option=""
            continue
        fi


        case "$arg" in
            -h|--help)
                usage
                exit_script
                ;;


            --skip-docker)
                SKIP_DOCKER=1
                continue
                ;;


            -u|--uuid|-d|--mount-dir|--mountpoint|--mount-point|-c|--compose|--compose-dir|--compose-file)
                case "$arg" in
                    -u|--uuid) value_option="uuid" ;;
                    -d|--mount-dir|--mountpoint|--mount-point) value_option="mount-dir" ;;
                    -c|--compose|--compose-dir|--compose-file) value_option="compose" ;;
                esac
                continue
                ;;


            -u=*|--uuid=*|-d=*|--mount-dir=*|--mountpoint=*|--mount-point=*|-c=*|--compose=*|--compose-dir=*|--compose-file=*)
                option_name="${arg%%=*}"
                option_value="${arg#*=}"


                case "$option_name" in
                    -u|--uuid) set_option_value "uuid" "$option_value" ;;
                    -d|--mount-dir|--mountpoint|--mount-point) set_option_value "mount-dir" "$option_value" ;;
                    -c|--compose|--compose-dir|--compose-file) set_option_value "compose" "$option_value" ;;
                esac
                continue
                ;;


            --)
                while [[ $# -gt 0 ]]; do
                    positional_count=$((positional_count + 1))
                    if is_uuid "$1"; then
                        UUID="$1"
                    elif is_path "$1"; then
                        if [[ "$positional_count" -eq 1 ]]; then
                            COMPOSE_DIR="$1"
                        elif [[ "$positional_count" -eq 2 ]]; then
                            MOUNT_POINT="$1"
                        else
                            log_error "位置参数过多：$1"
                            usage
                            exit 1
                        fi
                    else
                        log_error "无法识别参数：$1"
                        usage
                        exit 1
                    fi
                    shift
                done
                break
                ;;


            -*)
                log_error "未知选项：$arg"
                usage
                exit 1
                ;;


            *)
                positional_count=$((positional_count + 1))


                if is_uuid "$arg"; then
                    UUID="$arg"
                elif is_path "$arg"; then
                    if [[ "$positional_count" -eq 1 ]]; then
                        COMPOSE_DIR="$arg"
                    elif [[ "$positional_count" -eq 2 ]]; then
                        MOUNT_POINT="$arg"
                    elif [[ "$positional_count" -eq 3 ]]; then
                        if [[ -z "$COMPOSE_DIR" ]]; then
                            COMPOSE_DIR="$arg"
                        elif [[ -z "$MOUNT_POINT" || "$MOUNT_POINT" == "$DEFAULT_MOUNT_POINT" ]]; then
                            MOUNT_POINT="$arg"
                        else
                            log_error "位置参数过多：$arg"
                            usage
                            exit 1
                        fi
                    else
                        log_error "位置参数过多：$arg"
                        usage
                        exit 1
                    fi
                else
                    log_error "无法识别参数：$arg"
                    usage
                    exit 1
                fi
                ;;
        esac
    done


    if [[ -n "$value_option" ]]; then
        log_error "选项 -$value_option 缺少参数值"
        usage
        exit 1
    fi


    if [[ "$positional_count" -gt 0 ]] || [[ -n "$UUID" || -n "$COMPOSE_DIR" || "$MOUNT_POINT" != "$DEFAULT_MOUNT_POINT" || "$SKIP_DOCKER" -eq 1 ]]; then
        parse_interactive=0
    else
        parse_interactive=1
    fi


    if [[ "$parse_interactive" -eq 1 ]]; then
        clear
        echo
        list_beautify_all "${@:-}"
        read -r -p "$(echo -e "${gl_bai}请输入 UUID [${gl_lv}${DEFAULT_UUID}${gl_bai}]，输入 ${gl_huang}0${gl_bai} 返回: ${gl_bai}")" input_uuid
        input_uuid="${input_uuid// /}"


        if [[ "$input_uuid" == "0" ]]; then
            cancel_return || return 1
        elif [[ -z "$input_uuid" ]]; then
            UUID="$DEFAULT_UUID"
        elif is_uuid "$input_uuid"; then
            UUID="$input_uuid"
        else
            die "UUID 格式不正确：$input_uuid"
        fi


        read -r -p "$(echo -e "${gl_lan}请输入挂载目录 [${DEFAULT_MOUNT_POINT}]，输入 0 返回: ${gl_bai}")" input_mount
        input_mount="$(trim_space "$input_mount")"


        if [[ "$input_mount" == "0" ]]; then
            cancel_return || return 1
        elif [[ -z "$input_mount" ]]; then
            MOUNT_POINT="$DEFAULT_MOUNT_POINT"
        elif [[ "$input_mount" != /* ]]; then
            die "挂载目录必须是绝对路径：$input_mount"
        else
            MOUNT_POINT="$input_mount"
        fi


        read -r -p "$(echo -e "${gl_lan}请输入 Compose 路径，留空则不操作 Docker [${DEFAULT_COMPOSE_DIR}]，输入 0 返回: ${gl_bai}")" input_compose
        input_compose="$(trim_space "$input_compose")"


        if [[ "$input_compose" == "0" ]]; then
            cancel_return || return 1
        fi


        COMPOSE_DIR="$input_compose"
    fi


    if [[ -z "$UUID" ]]; then
        UUID="$DEFAULT_UUID"
    fi
}


prepare_compose() {
    RUN_COMPOSE=0
    COMPOSE_FILE=""


    if [[ "$SKIP_DOCKER" -eq 1 ]]; then
        log_warn "已指定 --skip-docker，本次不会停止或启动 Compose 容器"
        return 0
    fi


    if [[ -n "$COMPOSE_DIR" ]]; then
        RUN_COMPOSE=1


        if [[ -d "$COMPOSE_DIR" ]]; then
            COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
        elif [[ -f "$COMPOSE_DIR" ]]; then
            COMPOSE_FILE="$COMPOSE_DIR"
        else
            die "Compose 路径不存在：$COMPOSE_DIR"
        fi


        [[ -f "$COMPOSE_FILE" ]] || die "未找到 docker-compose.yml：$COMPOSE_FILE"
    else
        log_warn "未提供 Compose 路径，本次仅执行磁盘挂载/卸载，不操作 Docker Compose"
    fi
}


get_mountpoint() {
    local target_uuid="$1"
    local output


    output="$(lsblk -o UUID,MOUNTPOINT -l 2>/dev/null || true)"
    awk -v u="$target_uuid" '$1 == u && $2 != "" {print $2; exit}' <<<"$output"
}


wait_seconds() {
    local seconds="$1"
    local i


    printf '%s等待 %s 秒 ' "${gl_huang}" "${seconds}"
    for ((i = seconds; i > 0; i--)); do
        printf '%s.%s' "${gl_hong}" "${reset}"
        sleep 1
    done
    printf '%s\n' "${reset}"
}


check_root() {
    [[ "$EUID" -eq 0 ]] || die "请使用 root 或 sudo 执行此脚本"
}


check_command() {
    local cmd


    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || die "缺少命令：$cmd"
    done
}


precheck() {
    check_root
    check_command awk lsblk blkid mount umount


    if [[ "$RUN_COMPOSE" -eq 1 ]]; then
        if ! command -v docker >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
            die "缺少命令：docker 或 docker-compose"
        fi
    fi
}


stop_compose() {
    section "停止 Compose 容器"
    echo -e "Compose：${gl_lan}${COMPOSE_FILE}${gl_bai}"
    echo -e "${gl_hui}————————————————————————————————————————————————${gl_bai}"


    compose_has_running_container "$COMPOSE_FILE"
    local check_result=$?


    if [[ "$check_result" -eq 1 ]]; then
        log_ok "当前没有运行中的 Compose 容器"
        return 0
    elif [[ "$check_result" -eq 2 ]]; then
        log_warn "无法查询容器状态，仍尝试执行 down"
    fi


    docker_compose_run "$COMPOSE_FILE" down || die "容器停止失败，脚本终止"
    wait_compose_stopped "$COMPOSE_FILE" || die "容器未完全停止，为避免磁盘占用，脚本终止"
}


unmount_disk() {
    local current_mp
    local mp_new


    section "卸载 USB 硬盘"
    echo -e "UUID: ${gl_lv}${UUID}${gl_bai}"
    echo -e "${gl_hui}————————————————————————————————————————————————${gl_bai}"


    current_mp="$(get_mountpoint "$UUID")"


    if [[ -n "$current_mp" ]]; then
        echo -e "当前挂载点：${gl_lan}${current_mp}${gl_bai}"


        if umount "$current_mp" 2>/dev/null; then
            log_ok "普通卸载成功"
        else
            log_warn "普通卸载失败，尝试惰性卸载"
            umount -l "$current_mp" || die "惰性卸载失败：$current_mp"
            log_ok "已执行惰性卸载，等待占用释放后自动脱挂"
        fi
    else
        log_warn "当前未检测到挂载点，跳过卸载"
    fi


    wait_seconds "$WAIT_AFTER_UMOUNT"


    mp_new="$(get_mountpoint "$UUID")"
    if [[ -n "$mp_new" ]]; then
        log_error "UUID $UUID 仍然挂载于：$mp_new"
        die "本次不再继续执行挂载和容器操作"
    fi


    log_ok "UUID $UUID 已卸载或未挂载"
}


mount_disk() {
    local device
    local mp_check


    echo
    section "挂载 USB 硬盘"
    echo -e "挂载路径：${gl_lv}${MOUNT_POINT}${gl_bai}"
    echo -e "${gl_hui}————————————————————————————————————————————————${gl_bai}"


    device="$(blkid -U "$UUID" 2>/dev/null || true)"
    device="${device%%$'\n'*}"
    [[ -n "$device" ]] || die "未找到 UUID 对应的设备：$UUID"


    echo -e "设备路径：${gl_lan}${device}${gl_bai}"


    mkdir -p "$MOUNT_POINT" || die "无法创建挂载目录：$MOUNT_POINT"


    if command -v mountpoint >/dev/null 2>&1 && mountpoint -q "$MOUNT_POINT" 2>/dev/null; then
        die "挂载点已被占用：$MOUNT_POINT"
    fi


    mount "$device" "$MOUNT_POINT" || die "挂载失败：$device -> $MOUNT_POINT"
    log_ok "挂载成功"


    wait_seconds "$WAIT_AFTER_MOUNT"


    mp_check="$(get_mountpoint "$UUID")"
    [[ -n "$mp_check" ]] || die "挂载命令返回成功，但未检测到挂载点"
    [[ "$mp_check" == "$MOUNT_POINT" ]] || log_warn "实际挂载点 $mp_check 与配置 $MOUNT_POINT 不一致"


    log_ok "UUID $UUID 挂载点：$mp_check"
}


start_compose() {
    echo
    section "启动 Compose 容器"
    echo -e "Compose：${gl_lan}${COMPOSE_FILE}${gl_bai}"
    echo -e "${gl_hui}————————————————————————————————————————————————${gl_bai}"


    docker_compose_run "$COMPOSE_FILE" up -d || die "容器启动失败，请查看上方日志"


    echo
    docker_compose_run "$COMPOSE_FILE" ps
}


main() {
    parse_args "$@" || exit_script
    prepare_compose
    precheck


    clear


    if [[ "$RUN_COMPOSE" -eq 1 ]]; then
        stop_compose
    fi


    unmount_disk
    mount_disk


    if [[ "$RUN_COMPOSE" -ne 1 ]]; then
        echo
        log_ok "未提供 Compose 路径，跳过 Docker Compose 操作"
        echo
        log_ok "磁盘挂载流程执行完成"
        exit_script
    fi


    start_compose
    echo
    log_ok "全部执行完成"
    echo -e "${gl_hui}————————————————————————————————————————————————${gl_bai}"
    break_end
    exit_script
}


main "$@"
