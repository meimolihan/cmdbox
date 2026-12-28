#!/bin/bash
set -uo pipefail

BARK_SERVER_DEFAULT="${BARK_SERVER_DEFAULT:-https://api.day.app}"
BARK_ENV_FILE_DEFAULT="${BARK_ENV_FILE_DEFAULT:-/root/.mobufan/bark/linux_bark.env}"
LINUX_CONF_DEFAULT="${LINUX_CONF_DEFAULT:-/root/.mobufan/linux_bark.conf}"
BARK_REPORT_LOG_DEFAULT="${BARK_REPORT_LOG_DEFAULT:-/var/log/linux_bark_status.log}"
GROUP_NAME_DEFAULT="${GROUP_NAME_DEFAULT:-linux-status}"
HOST_NAME="${HOST_NAME:-$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo unknown)}"

# ============ 阈值默认值（可被 linux_bark.conf 覆盖） ============
CPU_WARN=85        # CPU 使用率 % 警告线
MEM_WARN=85        # 内存使用率 % 警告线
SWAP_WARN=80       # Swap 使用率 % 警告线
DISK_WARN=85       # 磁盘使用率 % 警告线
INODE_WARN=80      # inode 使用率 % 警告线
TEMP_WARN=80       # 温度 °C 警告线
LOAD_FACTOR=2      # 负载警告线 = CPU 核数 × LOAD_FACTOR
ZOMBIE_WARN=0      # 僵尸进程数量警告线（0 = 出现即警告）
NET_WARN=0         # 网卡累计流量 GiB 警告线（0 = 不检查）
CONN_WARN=0        # ESTABLISHED 连接数警告线（0 = 不检查）
HARD_OFFSET=10     # 超过「警告线 + HARD_OFFSET」判定为异常

ESC=$(printf '\033')
LOG_FILE=""

# ====================== Bark 配置 ======================
save_bark_env() {
    local dir old_umask
    dir="$(dirname "$BARK_ENV_FILE")"
    mkdir -p "$dir"
    chmod 700 "$dir" 2>/dev/null || true
    old_umask=$(umask)
    umask 077
    {
        [[ -n "${BARK_SERVER:-}" ]] && printf 'BARK_SERVER=%q\n' "$BARK_SERVER"
        [[ -n "${BARK_KEY:-}" ]]    && printf 'BARK_KEY=%q\n'    "$BARK_KEY"
        printf 'BARK_ICON=%q\n' "${BARK_ICON:-}"
    } > "$BARK_ENV_FILE"
    umask "$old_umask"
    chmod 600 "$BARK_ENV_FILE" 2>/dev/null || true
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

# ====================== 阈值配置 ======================
is_num() {
    [[ "${1:-}" =~ ^[0-9]+([.][0-9]+)?$ ]]
}

load_linux_conf() {
    local conf="${LINUX_CONF:-$LINUX_CONF_DEFAULT}"
    local _cpu=$CPU_WARN _mem=$MEM_WARN _swap=$SWAP_WARN _disk=$DISK_WARN
    local _inode=$INODE_WARN _temp=$TEMP_WARN _load=$LOAD_FACTOR
    local _zombie=$ZOMBIE_WARN _net=$NET_WARN _conn=$CONN_WARN

    [[ -f "$conf" ]] || return 0
    if ! bash -n "$conf" 2>/dev/null; then
        echo "警告: $conf 语法错误，已使用默认阈值" >&2
        return 0
    fi

    set +u
    # shellcheck disable=SC1090
    source "$conf" 2>/dev/null
    set -u

    is_num "$CPU_WARN"    || CPU_WARN=$_cpu
    is_num "$MEM_WARN"    || MEM_WARN=$_mem
    is_num "$SWAP_WARN"   || SWAP_WARN=$_swap
    is_num "$DISK_WARN"   || DISK_WARN=$_disk
    is_num "$INODE_WARN"  || INODE_WARN=$_inode
    is_num "$TEMP_WARN"   || TEMP_WARN=$_temp
    is_num "$LOAD_FACTOR" || LOAD_FACTOR=$_load
    is_num "$ZOMBIE_WARN" || ZOMBIE_WARN=$_zombie
    is_num "$NET_WARN"    || NET_WARN=$_net
    is_num "$CONN_WARN"   || CONN_WARN=$_conn
    return 0
}

# ====================== 输出与配色 ======================
init_colors() {
    if [[ -t 1 ]]; then
        C_R=$'\033[38;5;9m'
        C_G=$'\033[38;5;10m'
        C_Y=$'\033[38;5;11m'
        C_B=$'\033[38;5;32m'
        C_C=$'\033[38;5;14m'
        C_D=$'\033[38;5;59m'
        C_W=$'\033[38;5;15m'
        C_0=$'\033[0m'
    else
        C_R="" C_G="" C_Y="" C_B="" C_C="" C_D="" C_W="" C_0=""
    fi
}

init_log() {
    local dir
    LOG_FILE="${BARK_REPORT_LOG:-$BARK_REPORT_LOG_DEFAULT}"
    dir="$(dirname "$LOG_FILE")"
    mkdir -p "$dir" 2>/dev/null || true
    if [[ ! -w "$dir" ]]; then
        LOG_FILE="/tmp/linux_bark_status.log"
    fi
    {
        echo ""
        echo "==================== $(date '+%Y-%m-%d %H:%M:%S') ===================="
    } >> "$LOG_FILE" 2>/dev/null || LOG_FILE="/tmp/linux_bark_status.log"
}

# 屏幕带颜色输出，同时把去色后的内容追加到报告日志
say() {
    printf '%b\n' "$*"
    printf '%b\n' "$*" | sed "s/${ESC}\[[0-9;]*m//g" >> "$LOG_FILE" 2>/dev/null || true
}

say_raw() {
    printf '%s\n' "$*"
    printf '%s\n' "$*" >> "$LOG_FILE" 2>/dev/null || true
}

section() {
    say ""
    say "${C_C}── $1 ${C_D}──────────────────────────────${C_0}"
}

dot() {
    case "$1" in
        ok)   printf '%s●%s' "$C_G" "$C_0" ;;
        warn) printf '%s●%s' "$C_Y" "$C_0" ;;
        bad)  printf '%s●%s' "$C_R" "$C_0" ;;
        *)    printf '%s○%s' "$C_D" "$C_0" ;;
    esac
}

# 数值判定：v>=hard → bad，v>=warn → warn，否则 ok
judge_num() {
    awk -v v="${1:-0}" -v w="${2:-0}" -v h="${3:-0}" 'BEGIN{
        if (h > 0 && v + 0 >= h + 0) print "bad";
        else if (v + 0 >= w + 0) print "warn";
        else print "ok";
    }'
}

# 字节/KB 转可读单位（入参为 KB）
fmt_kb() {
    awk -v k="${1:-0}" 'BEGIN{
        v = k * 1024;
        if (v <= 0) { print "0 B"; exit }
        split("B KiB MiB GiB TiB PiB", u, " ");
        i = 1;
        while (v >= 1024 && i < 6) { v = v / 1024; i++ }
        if (i == 1) printf "%d %s", v, u[1];
        else printf "%.1f %s", v, u[i];
    }'
}

pct() {
    awk -v a="${1:-0}" -v b="${2:-0}" 'BEGIN{
        if (b + 0 <= 0) { print "0.0"; exit }
        printf "%.1f", (a + 0) * 100 / (b + 0);
    }'
}

# ====================== 巡检主体 ======================
CHECK_TOTAL=0
CHECK_OK=0
CHECK_WARN=0
CHECK_BAD=0
CHECK_SKIP=0
PROBLEMS=""

record() {
    local lv="$1" msg="$2"
    say "  $(dot "$lv") $msg"
    case "$lv" in
        ok)   CHECK_OK=$((CHECK_OK + 1)) ;;
        warn) CHECK_WARN=$((CHECK_WARN + 1)); PROBLEMS+="警告|${msg}"$'\n' ;;
        bad)  CHECK_BAD=$((CHECK_BAD + 1));  PROBLEMS+="异常|${msg}"$'\n' ;;
        *)    CHECK_SKIP=$((CHECK_SKIP + 1)) ;;
    esac
}

check_linux_health() {
    local BARK_ENV_FILE="${BARK_ENV_FILE:-$BARK_ENV_FILE_DEFAULT}"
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
            # shellcheck disable=SC1090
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

    load_linux_conf
    init_colors
    init_log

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

    local kernel_str cores up_s up_d up_h uptime_str
    kernel_str="$(uname -r 2>/dev/null || echo -)"
    cores="$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)"
    up_s="$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)"
    up_d=$((up_s / 86400))
    up_h=$(((up_s % 86400) / 3600))
    uptime_str="${up_d} 天 ${up_h} 小时"

    say "${C_C}Linux 系统健康巡检 · 13 项${C_0}"
    say "${C_D}阈值: CPU ${CPU_WARN}% / 内存 ${MEM_WARN}% / Swap ${SWAP_WARN}% / 磁盘 ${DISK_WARN}% / inode ${INODE_WARN}% / 温度 ${TEMP_WARN}°C${C_0}"
    say "${C_D}主机: ${HOST_NAME}　内核: ${kernel_str}　运行: ${uptime_str}　${cores} 核${C_0}"
    say "${C_D}时间: $(date '+%Y-%m-%d %H:%M:%S')　报告: ${LOG_FILE}${C_0}"

    # ---------------- 资源占用 ----------------
    section "资源占用"

    # CPU
    local t1 i1 w1 t2 i2 w2 dt di dw cpu_pct io_pct cpu_lv
    read -r t1 i1 w1 < <(awk '/^cpu /{s=0; for(i=2;i<=NF;i++) s+=$i; printf "%d %d %d\n", s, $5, $6}' /proc/stat)
    sleep 1
    read -r t2 i2 w2 < <(awk '/^cpu /{s=0; for(i=2;i<=NF;i++) s+=$i; printf "%d %d %d\n", s, $5, $6}' /proc/stat)
    dt=$((t2 - t1)); di=$((i2 - i1)); dw=$((w2 - w1))
    if (( dt > 0 )); then
        cpu_pct=$(awk -v d="$dt" -v i="$di" 'BEGIN{printf "%.1f", (d - i) * 100 / d}')
        io_pct=$(awk -v d="$dt" -v i="$dw" 'BEGIN{printf "%.1f", i * 100 / d}')
        cpu_lv=$(judge_num "$cpu_pct" "$CPU_WARN" "$(awk -v w="$CPU_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$cpu_lv" "CPU 使用率：${cpu_pct}%（iowait ${io_pct}%　${cores} 核）"
    else
        record skip "CPU 使用率：采样失败（/proc/stat 不可读）"
    fi

    # 负载
    local l1 l5 l15 _rest load_warn load_hard load_lv
    if read -r l1 l5 l15 _rest < /proc/loadavg 2>/dev/null; then
        load_warn=$(awk -v c="$cores" -v f="$LOAD_FACTOR" 'BEGIN{printf "%.2f", c * f}')
        load_hard=$(awk -v w="$load_warn" 'BEGIN{printf "%.2f", w * 1.5}')
        load_lv=$(judge_num "$l1" "$load_warn" "$load_hard")
        record "$load_lv" "系统负载：${l1} / ${l5} / ${l15}（1/5/15 分钟，警告线 ${load_warn}）"
    else
        record skip "系统负载：/proc/loadavg 不可读"
    fi

    # 内存
    local mem_total mem_avail mem_pct mem_lv
    mem_total=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    mem_avail=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
    if [[ -z "$mem_avail" ]]; then
        mem_avail=$(awk '/^MemFree:/{f=$2} /^Buffers:/{b=$2} /^Cached:/{c=$2} END{print f+b+c}' /proc/meminfo 2>/dev/null)
    fi
    if [[ -n "$mem_total" && -n "$mem_avail" ]]; then
        mem_pct=$(pct "$((mem_total - mem_avail))" "$mem_total")
        mem_lv=$(judge_num "$mem_pct" "$MEM_WARN" "$(awk -v w="$MEM_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$mem_lv" "内存：$(fmt_kb $((mem_total - mem_avail))) / $(fmt_kb "$mem_total")（${mem_pct}%）"
    else
        record skip "内存：/proc/meminfo 不可读"
    fi

    # Swap
    local swap_total swap_free swap_pct swap_lv
    swap_total=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    swap_free=$(awk '/^SwapFree:/{print $2}' /proc/meminfo 2>/dev/null)
    if [[ "${swap_total:-0}" -eq 0 ]]; then
        record ok "Swap：未启用"
    elif [[ -n "$swap_total" && -n "$swap_free" ]]; then
        swap_pct=$(pct "$((swap_total - swap_free))" "$swap_total")
        swap_lv=$(judge_num "$swap_pct" "$SWAP_WARN" "$(awk -v w="$SWAP_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$swap_lv" "Swap：$(fmt_kb $((swap_total - swap_free))) / $(fmt_kb "$swap_total")（${swap_pct}%）"
    else
        record skip "Swap：/proc/meminfo 不可读"
    fi

    # ---------------- 磁盘与温度 ----------------
    section "磁盘与温度"

    local df_rows root_line root_pct root_lv root_fs root_sz root_used
    df_rows="$(df -P -l -x tmpfs -x devtmpfs -x squashfs -x overlay -x iso9660 2>/dev/null)"
    root_line="$(printf '%s\n' "$df_rows" | awk 'NR>1 && $6=="/" && $1 ~ /^\/dev\// {print $1"|"$2"|"$3"|"$5; exit}')"
    if [[ -z "$root_line" ]]; then
        root_line="$(printf '%s\n' "$df_rows" | awk 'NR>1 && $6=="/" {print $1"|"$2"|"$3"|"$5; exit}')"
    fi
    if [[ -n "$root_line" ]]; then
        IFS='|' read -r root_fs root_sz root_used root_pct <<< "$root_line"
        root_lv=$(judge_num "${root_pct%\%}" "$DISK_WARN" "$(awk -v w="$DISK_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$root_lv" "根分区 /（${root_fs}）：$(fmt_kb "$root_used") / $(fmt_kb "$root_sz")（${root_pct}）"
    else
        record skip "根分区：df 无输出"
    fi

    local worst_disk
    worst_disk="$(printf '%s\n' "$df_rows" | awk 'NR>1 && $6!="/" && $1 ~ /^\/dev\// {
            p = $5; gsub("%", "", p);
            if (p + 0 >= max + 0) { max = p; mp = $6; sz = $2; us = $3 }
        } END{ if (mp != "") print mp"|"sz"|"us"|"max}')"
    if [[ -n "$worst_disk" ]]; then
        local d_mp d_sz d_used d_pct d_lv
        IFS='|' read -r d_mp d_sz d_used d_pct <<< "$worst_disk"
        d_lv=$(judge_num "$d_pct" "$DISK_WARN" "$(awk -v w="$DISK_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$d_lv" "数据盘 ${d_mp}：$(fmt_kb "$d_used") / $(fmt_kb "$d_sz")（${d_pct}%，取最差挂载点）"
    else
        record ok "数据盘：无额外挂载点"
    fi

    local worst_inode
    worst_inode="$(df -P -i -l -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk '
        NR>1 {
            p = $5; gsub("%", "", p);
            if ($1 ~ /^\/dev\//) {
                if (p + 0 >= dmax + 0) { dmax = p; dmp = $6 }
            } else if (p + 0 >= omax + 0) { omax = p; omp = $6 }
        }
        END {
            if (dmp != "") print dmp"|"dmax;
            else if (omp != "") print omp"|"omax;
        }')"
    if [[ -n "$worst_inode" ]]; then
        local i_mp i_pct i_lv
        IFS='|' read -r i_mp i_pct <<< "$worst_inode"
        i_lv=$(judge_num "$i_pct" "$INODE_WARN" "$(awk -v w="$INODE_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$i_lv" "inode：${i_pct}%（${i_mp} 最差，警告线 ${INODE_WARN}%）"
    else
        record skip "inode：df -i 无输出"
    fi

    # 温度
    local tf tval tname cpu_t nv_t all_t="" temp_lv temp_desc=""
    cpu_t=""; nv_t=""
    for tf in /sys/class/hwmon/hwmon*/temp*_input; do
        [[ -r "$tf" ]] || continue
        tval="$(cat "$tf" 2>/dev/null || true)"
        [[ "$tval" =~ ^[0-9]+$ ]] || continue
        tval=$((tval / 1000))
        tname="$(cat "${tf%/*}/name" 2>/dev/null || true)"
        case "$tname" in
            coretemp|k10temp|zenpower|cpu_thermal|soc_thermal)
                if [[ -z "$cpu_t" ]] || (( tval > cpu_t )); then cpu_t=$tval; fi
                if [[ -z "$all_t" ]] || (( tval > all_t )); then all_t=$tval; fi
                ;;
            nvme)
                if [[ -z "$nv_t" ]] || (( tval > nv_t )); then nv_t=$tval; fi
                if [[ -z "$all_t" ]] || (( tval > all_t )); then all_t=$tval; fi
                ;;
        esac
    done
    if [[ -n "$all_t" ]]; then
        [[ -n "$cpu_t" ]] && temp_desc+="CPU ${cpu_t}°C　"
        [[ -n "$nv_t" ]] && temp_desc+="NVMe ${nv_t}°C　"
        temp_desc="${temp_desc%　}"
        temp_lv=$(judge_num "$all_t" "$TEMP_WARN" "$(awk -v w="$TEMP_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
        record "$temp_lv" "温度：${temp_desc}（最高 ${all_t}°C）"
    else
        record skip "温度：未检测到 hwmon 传感器"
    fi

    # ---------------- 系统事件 ----------------
    section "系统事件（开机以来）"

    local zombies procs z_lv
    zombies="$(ps -eo stat= 2>/dev/null | grep -c '^Z' || true)"
    zombies="${zombies:-0}"
    procs="$(ls -d /proc/[0-9]* 2>/dev/null | wc -l | tr -d ' ')"
    procs="${procs:-0}"
    if (( zombies > 5 )); then
        z_lv="bad"
    elif (( zombies > ${ZOMBIE_WARN%.*} )); then
        z_lv="warn"
    else
        z_lv="ok"
    fi
    record "$z_lv" "僵尸进程：${zombies} 个（进程总数 ${procs}）"

    local dm oom ioerr mce kern_lv
    kern_lv="ok"; oom=0; ioerr=0; mce=0
    if command -v dmesg >/dev/null 2>&1; then
        dm="$(dmesg 2>/dev/null || true)"
    fi
    if [[ -n "${dm:-}" ]]; then
        oom="$(printf '%s\n' "$dm" | grep -ciE 'out of memory|oom-kill|killed process' 2>/dev/null || true)"
        ioerr="$(printf '%s\n' "$dm" | grep -ciE 'i/o error|blk_update_request|ext4-fs error|buffer i/o error|xfs.*corrupt' 2>/dev/null || true)"
        mce="$(printf '%s\n' "$dm" | grep -ciE 'machine check|mce:' 2>/dev/null || true)"
        oom="${oom:-0}"; ioerr="${ioerr:-0}"; mce="${mce:-0}"
        if (( oom + ioerr + mce > 0 )); then kern_lv="bad"; fi
        record "$kern_lv" "内核告警：OOM ${oom}　I/O 错误 ${ioerr}　MCE ${mce}"
    else
        record skip "内核告警：dmesg 不可用（需 root 或 kernel.dmesg_restrict=0）"
    fi

    local failed_units fs_lv
    if command -v systemctl >/dev/null 2>&1; then
        failed_units="$(systemctl --failed --no-legend --no-pager 2>/dev/null | grep -c . || true)"
        failed_units="${failed_units:-0}"
        if (( failed_units > 0 )); then fs_lv="bad"; else fs_lv="ok"; fi
        local failed_list=""
        if (( failed_units > 0 )); then
            failed_list="$(systemctl --failed --no-legend --no-pager 2>/dev/null | awk '{print $1}' | paste -sd ',' - 2>/dev/null || true)"
        fi
        record "$fs_lv" "失败服务：systemd failed ${failed_units} 个${failed_list:+（${failed_list}）}"
    else
        record skip "失败服务：未使用 systemd"
    fi

    # ---------------- 网络与其他 ----------------
    section "网络与其他"

    local iface rx tx rx_gib tx_gib net_lv net_desc
    iface="$(ip -o route show default 2>/dev/null | awk '{print $5; exit}')"
    if [[ -z "$iface" ]]; then
        iface="$(awk '/^[[:space:]]*0\.0\.0\.0/{print $1; exit}' /proc/net/route 2>/dev/null)"
    fi
    if [[ -n "$iface" ]]; then
        read -r rx tx < <(awk -v n="$iface" '{gsub(":", "", $1); if ($1 == n) printf "%s %s\n", $2, $10}' /proc/net/dev 2>/dev/null)
        if [[ -n "${rx:-}" ]]; then
            net_lv="ok"
            if (( ${NET_WARN%.*} > 0 )); then
                rx_gib=$(awk -v b="$rx" 'BEGIN{printf "%.2f", b/1024/1024/1024}')
                tx_gib=$(awk -v b="$tx" 'BEGIN{printf "%.2f", b/1024/1024/1024}')
                net_lv=$(judge_num "$(awk -v a="$rx_gib" -v b="$tx_gib" 'BEGIN{printf "%.2f", a+b}')" "$NET_WARN" "$(awk -v w="$NET_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
            fi
            record "$net_lv" "网卡 ${iface}：RX $(fmt_kb $((rx / 1024)))　TX $(fmt_kb $((tx / 1024)))（开机累计）"
        else
            record skip "网卡 ${iface}：/proc/net/dev 无该网卡数据"
        fi
    else
        record skip "网卡：未找到默认路由网卡"
    fi

    local conn tw conn_lv
    if command -v ss >/dev/null 2>&1; then
        conn="$(ss -tan 2>/dev/null | awk 'NR>1 && $1=="ESTAB"{c++} END{print c+0}')"
        tw="$(ss -tan 2>/dev/null | awk 'NR>1 && $1=="TIME-WAIT"{c++} END{print c+0}')"
    else
        read -r conn tw < <(awk 'NR>1{if ($4=="01") e++; else if ($4=="06") t++} END{printf "%d %d\n", e+0, t+0}' /proc/net/tcp 2>/dev/null)
    fi
    conn="${conn:-0}"; tw="${tw:-0}"
    conn_lv="ok"
    if (( ${CONN_WARN%.*} > 0 )); then
        conn_lv=$(judge_num "$conn" "$CONN_WARN" "$(awk -v w="$CONN_WARN" -v o="$HARD_OFFSET" 'BEGIN{printf "%d", w+o}')")
    fi
    record "$conn_lv" "TCP 连接：ESTABLISHED ${conn} 个　TIME_WAIT ${tw} 个"

    # ---------------- 汇总 ----------------
    CHECK_TOTAL=$((CHECK_OK + CHECK_WARN + CHECK_BAD))
    local skip_part=""
    (( CHECK_SKIP > 0 )) && skip_part=" · 跳过 ${CHECK_SKIP}"

    say ""
    say "${C_C}汇总${C_0}"
    say "  检查 ${CHECK_TOTAL} 项 · ${C_G}正常 ${CHECK_OK}${C_0} · ${C_Y}警告 ${CHECK_WARN}${C_0} · ${C_R}异常 ${CHECK_BAD}${C_0}${skip_part}"

    if [[ -n "$PROBLEMS" ]]; then
        say ""
        say "${C_C}问题明细${C_0}"
        printf '%s' "$PROBLEMS" | while IFS='|' read -r lv msg; do
            [[ -z "$lv" ]] && continue
            if [[ "$lv" == "异常" ]]; then
                say "  ${C_R}✖ ${msg}${C_0}"
            else
                say "  ${C_Y}⚠ ${msg}${C_0}"
            fi
        done
    fi

    say ""
    say "${C_D}报告已追加: ${LOG_FILE}${C_0}"

    # ---------------- 推送 ----------------
    if [[ $PUSH_ENABLED -ne 1 ]]; then
        echo
        echo "未启用推送 (Bark 配置无效或用户跳过)。"
        return 0
    fi

    local push_title push_body ip_addr i
    ip_addr=""
    if [[ -n "${iface:-}" ]] && command -v ip >/dev/null 2>&1; then
        ip_addr="$(ip -4 addr show "$iface" 2>/dev/null | awk '/inet /{print $2; exit}' | cut -d/ -f1)"
    fi

    if (( CHECK_BAD > 0 )); then
        push_title="🔴 Linux 巡检 ${CHECK_BAD} 项异常"
    elif (( CHECK_WARN > 0 )); then
        push_title="🟡 Linux 巡检 ${CHECK_WARN} 项警告"
    else
        push_title="🟢 Linux 巡检全部正常"
    fi

    push_body="主机: ${HOST_NAME}${ip_addr:+ (${ip_addr})}
检查: ${CHECK_TOTAL} 项 · 正常 ${CHECK_OK} · 警告 ${CHECK_WARN} · 异常 ${CHECK_BAD}"
    if [[ -n "$PROBLEMS" ]]; then
        local count=0
        while IFS='|' read -r lv msg; do
            [[ -z "$lv" ]] && continue
            (( count++ ))
            (( count > 5 )) && break
            push_body+=$'\n'"${lv}: ${msg}"
        done <<< "$PROBLEMS"
    fi
    push_body+=$'\n'"报告: ${LOG_FILE}"

    local json_payload
    if command -v python3 >/dev/null 2>&1; then
        json_payload=$(printf '%s' "$push_body" | python3 -c '
import sys, json
d = {"title": sys.argv[1], "body": sys.stdin.read(), "group": sys.argv[2], "sound": sys.argv[3]}
if len(sys.argv) > 4 and sys.argv[4]:
    d["icon"] = sys.argv[4]
print(json.dumps(d, ensure_ascii=False))
' "$push_title" "$group_name" "$([[ $CHECK_BAD -gt 0 || $CHECK_WARN -gt 0 ]] && echo alarm || echo bell)" "${BARK_ICON:-}")
    else
        local escaped_body escaped_icon icon_part sound
        escaped_body=$(printf '%s' "$push_body" | sed ':a;N;$!ba;s/\\/\\\\/g; s/"/\\"/g; s/\n/\\n/g')
        if [[ -n "${BARK_ICON:-}" ]]; then
            escaped_icon=$(printf '%s' "$BARK_ICON" | sed 's/\\/\\\\/g; s/"/\\"/g')
            icon_part=",\"icon\":\"$escaped_icon\""
        else
            icon_part=""
        fi
        if (( CHECK_BAD > 0 || CHECK_WARN > 0 )); then sound="alarm"; else sound="bell"; fi
        local escaped_title
        escaped_title=$(printf '%s' "$push_title" | sed 's/\\/\\\\/g; s/"/\\"/g')
        json_payload=$(printf '{"title":"%s","body":"%s","group":"%s","sound":"%s"%s}' \
            "$escaped_title" "$escaped_body" "$group_name" "$sound" "$icon_part")
    fi

    echo
    if curl -sS -X POST "$BARK_SERVER/$BARK_KEY" \
        -H 'Content-Type: application/json; charset=utf-8' \
        -d "$json_payload" >/dev/null 2>&1; then
        echo "Bark 推送已发送 (服务器: $BARK_SERVER)"
    else
        echo "Bark 推送失败，请检查服务器地址和 Key。" >&2
    fi

    return 0
}

usage() {
    cat <<'__CMDBOX_LINUX_BARK_USAGE__'
Linux 系统健康巡检 + Bark 推送

用法:
  bash linux_bark_inst.sh              巡检全部 13 项并推送
  bash linux_bark_inst.sh --health     同无参数，仅健康巡检模块
  bash linux_bark_inst.sh --help       显示本帮助

环境变量:
  BARK_SERVER         Bark 服务器地址     (默认 https://api.day.app)
  BARK_KEY            Bark 设备 Key
  BARK_ICON           通知图标 URL
  BARK_ENV_FILE       Bark 配置文件       (默认 /root/.mobufan/bark/linux_bark.env)
  LINUX_CONF          阈值配置文件        (默认 /root/.mobufan/linux_bark.conf)
  BARK_REPORT_LOG     报告日志路径        (默认 /var/log/linux_bark_status.log)
  GROUP_NAME          Bark 分组名         (默认 linux-status)
__CMDBOX_LINUX_BARK_USAGE__
}

if [[ "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
    case "${1:-}" in
        ""|--health|-a|--all|-h)
            if [[ "${1:-}" == "-h" ]]; then
                usage
                exit 0
            fi
            check_linux_health
            exit $?
            ;;
        --help|help)
            usage
            exit 0
            ;;
        *)
            echo "未知参数: $1" >&2
            echo
            usage
            exit 1
            ;;
    esac
fi
