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

break_end() {
    echo -e "${gl_lv}操作完成${gl_bai}"
    echo -e "${gl_bai}按任意键继续 ${gl_hong}.${gl_huang}.${gl_lv}.${gl_bai}\c"
    read -r -n 1 -s -r -p ""
    echo ""
    clear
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
    clear
    if [[ -n "$arg" ]]; then
        echo -e "${gl_zi}>>> Linux磁盘 & UUID 列表（过滤：${arg}）${gl_bai}"
    else
        echo -e "${gl_zi}>>> Linux磁盘 & UUID 列表${gl_bai}"
    fi
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    list_beautify_linux_disk_uuid "$arg"
    echo -e "${gl_bufan}————————————————————————————————————————————————${gl_bai}"
    break_end
}

list_beautify_all "${@:-}"