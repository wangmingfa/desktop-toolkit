#!/usr/bin/env bash
# =============================================================================
# desktop-toolkit / 交互控件库
# 自适应：容器用 zenity，宿主机 KDE 用 kdialog
# 使用前先 source common.sh（提供 dt_detect_gui）
# =============================================================================

GUI="${GUI:-$(dt_detect_gui)}"

# 全局退出标志：dt_menu 追加"退出程序"项，选中即写标志并返回 __quit；
# 各菜单循环加 __quit) exit 0 处理；main.sh 子菜单循环顶
# 再查标志，让"模块内退出"连带退出主程序（模块是子进程，exit 杀不到父进程）。
DT_QUIT_FLAG="${DT_QUIT_FLAG:-${TMPDIR:-/tmp}/dt_quit_flag}"
dt_quit_set() { touch "$DT_QUIT_FLAG"; }
dt_quit_clear() { rm -f "$DT_QUIT_FLAG"; }
dt_quit_pending() { [ -f "$DT_QUIT_FLAG" ]; }

# 勾选菜单的状态回传：dt_menu 常被 $( ) 捕获调用（子进程），全局变量传不出来，
# 所以勾选集写在固定文件里（每行一个 key），调用方用 dt_checked <key> 查询。
DT_CHECKED_FILE="${DT_CHECKED_FILE:-${TMPDIR:-/tmp}/dt_checked_file}"
dt_checked() { # <key> → 0=已勾选
    [ -f "$DT_CHECKED_FILE" ] && grep -qxF "$1" "$DT_CHECKED_FILE" 2>/dev/null
}
dt_checked_write() { # <key...> �体重写勾选文件（无参=清空）
    : > "$DT_CHECKED_FILE" 2>/dev/null || return 0
    local k
    for k in "$@"; do echo "$k" >> "$DT_CHECKED_FILE"; done
}
dt_checked_count() {
    local n=""
    n=$(grep -c . "$DT_CHECKED_FILE" 2>/dev/null || true)
    echo "${n:-0}"
}

# dt_menu：GUI 用 zenity/kdialog；GUI=none 时退化为文本菜单(TUI)。
# 行格式: "key|label|desc[|gui]" —— 第 4 字段为 gui 表示"需要 GUI 环境"，
# 在 TUI(GUI=none)下自动隐藏该行。
dt_menu() { # title text "key|label|desc[|gui]" ...
    local title="$1" text="$2"; shift 2
    local -a rows=()
    local row key label desc needgui
    for row in "$@"; do
        IFS='|' read -r key label desc needgui <<< "$row"
        [ "$GUI" = none ] && [ "$needgui" = gui ] && continue   # TUI 隐藏 GUI 专属项
        rows+=("$row")
    done
    # 统一追加"退出程序"：任何菜单都能直接退出（选中→写标志+返回 __quit，
    # 各菜单循环 __quit) exit 0 处理；主菜单不再需要单独 exit 项）。
    rows+=("__quit|退出程序|直接退出本程序")
    if [ "$GUI" = zenity ]; then
        local args=()
        for row in "${rows[@]}"; do
            IFS='|' read -r key label desc _ <<< "$row"
            args+=("$key" "$label" "$desc")
        done
        local sel
        sel=$(zenity --list --title="$title" --text="$text" --width=760 --height=640 \
            --column="编号" --column="选项" --column="说明" \
            --print-column=1 "${args[@]}" 2>/dev/null) || return 1
        [ "$sel" = __quit ] && dt_quit_set
        echo "$sel"
    elif [ "$GUI" = kdialog ]; then
        local args=()
        for row in "${rows[@]}"; do
            IFS='|' read -r key label desc _ <<< "$row"
            [ -n "$desc" ] && args+=("$key" "$label — $desc") || args+=("$key" "$label")
        done
        local sel
        sel=$(kdialog --title "$title" --geometry 760x640 --menu "$text" "${args[@]}" 2>/dev/null) || return 1
        [ "$sel" = __quit ] && dt_quit_set
        echo "$sel"
    else
        # TUI：交互终端用"备用屏幕 + 方向键选择"；非 tty（管道/CI/测试）退化为数字菜单。
        # 菜单/提示走 stderr（dt_menu 常被 $( ) 捕获返回值，stdout 只输出所选 key）。
        if [[ -t 2 ]]; then
            # ---- 交互模式：备用屏幕 + 高亮移动 + 内部勾选状态 ----
            # 勾选行([x]/[ ])的状态在 dt_menu 内部维护：空格/回车就地切换（不退出菜单，
            # 无闪烁、焦点不丢），a/i 全选反选；返回时经状态文件回传给调用方。
            local -a labels=() ckeys=()
            local -A checked=()
            local _k _seq _cb=""
            for row in "${rows[@]}"; do
                IFS='|' read -r _k label desc needgui <<< "$row"
                local st=0
                if [ "$needgui" = off ]; then
                    st=1; label="${label#\[✓] }"   # 第 4 字段 off = 禁用行（灰显，不可勾选）
                elif [[ "$label" == '[x]'* || "$label" == '☑'* || "$label" == '[✓]'* ]]; then
                    checked[$_k]=1; _cb=1; label="${label#\[x\] }"; label="${label#☑ }"; label="${label#\[✓] }"
                elif [[ "$label" == '☐'* || "$label" == '[ ]'* ]]; then
                    checked[$_k]=0; _cb=1; label="${label#☐ }"; label="${label#\[ \] }"
                fi
                # 分隔符用 \x1f（非空白，read 不折叠；\v 属空白字符会被折叠导致字段错位）
                labels+=("$label"$'\x1f'"$desc"$'\x1f'"$st")
                ckeys+=("$_k")
            done
            local n=${#rows[@]} sel=0 i key pressed=""
            [ "$n" -eq 0 ] && { echo "  （无可用选项，本菜单在 TUI 模式下为空）" >&2; return 0; }
            printf '\033[?1049h' >&2          # 进入备用屏幕
            while true; do
                printf '\033[H\033[2J' >&2    # 清备用屏并回左上角
                echo "──────────────── $title ────────────────" >&2
                [ -n "$text" ] && echo "$text" >&2
                for (( i = 0; i < n; i++ )); do
                    IFS=$'\x1f' read -r label desc st <<< "${labels[$i]}"
                    # 禁用行（[✓] 已装/不可取消）：整行灰显，不参与勾选
                    if [ "${st:-0}" = 1 ]; then
                        if (( i == sel )); then
                            printf '\033[90m > [✓] %-28s %s\033[0m\n' "$label" "${desc:+($desc)}" >&2
                        else
                            printf '\033[90m   [✓] %-28s %s\033[0m\n' "$label" "${desc:+($desc)}" >&2
                        fi
                        continue
                    fi
                    local mark="" ck
                    ck="${checked[${ckeys[$i]}]:-}"
                    [ "$ck" = 1 ] && mark="[✓] " || mark="[ ] "
                    [ -z "$ck" ] && mark=""
                    if (( i == sel )); then
                        printf '\033[7m > %s%-28s %s\033[0m\n' "$mark" "$label" "${desc:+($desc)}" >&2
                    else
                        printf '   %s%-28s %s\n' "$mark" "$label" "${desc:+($desc)}" >&2
                    fi
                done
                if [ -n "$_cb" ]; then
                    echo "  ↑/↓ 移动，空格/回车 勾选/确认，a 全选，i 反选，q 取消" >&2
                else
                    echo "  ↑/↓ 或 j/k 移动，回车确认，q/Esc 取消" >&2
                fi
                read -rsn1 _k || break        # EOF → 取消
                case "$_k" in
                    $'\x1b')                  # ESC：可能是方向键序列，也可能单独退出
                        _seq=""
                        if IFS= read -rsn2 -t 0.1 _seq && [ "$_seq" = '[A' ]; then
                            (( sel = (sel + n - 1) % n ))
                        elif [ "$_seq" = '[B' ]; then
                            (( sel = (sel + 1) % n ))
                        else
                            pressed="cancel"; break
                        fi
                        ;;
                    $'\x0d'|$'\x0a'|''|' ')        # 回车确认；勾选行上=就地切换（不退出）
                        key="${ckeys[$sel]}"
                        if [ -n "${checked[$key]:-}" ]; then
                            checked[$key]=$(( 1 - checked[$key] ))
                        else
                            pressed="ok"; break
                        fi
                        ;;
                    'a'|'A')                        # 全选（勾选行全置 1）
                        [ -n "$_cb" ] && for i in "${!checked[@]}"; do checked[$i]=1; done
                        ;;
                    'i'|'I')                        # 反选（勾选行取反）
                        [ -n "$_cb" ] && for i in "${!checked[@]}"; do checked[$i]=$(( 1 - checked[$i] )); done
                        ;;
                    'j') (( sel = (sel + 1) % n )) ;;
                    'k') (( sel = (sel + n - 1) % n )) ;;
                    'q'|'Q'|'h'|'H'|$'\x7f') pressed="cancel"; break ;;
                esac
            done
            printf '\033[?1049l' >&2          # 离开备用屏幕，还原主屏
            # 勾选状态经状态文件回传（dt_menu 常在 $( ) 子进程里，全局变量传不出）
            local -a _done=()
            for i in "${!checked[@]}"; do
                [ "${checked[$i]}" = 1 ] && _done+=("$i")
            done
            dt_checked_write "${_done[@]}"
            if [ "$pressed" = ok ]; then
                IFS='|' read -r key _ _ _ <<< "${rows[$sel]}"
                [ "$key" = __quit ] && dt_quit_set
                echo "$key"
            else
                return 1
            fi
        else
            # ---- 非 tty 回退：编号数字菜单（管道/CI/测试） ----
        echo >&2
        echo "──────────────── $title ────────────────" >&2
        [ -n "$text" ] && echo "$text" >&2
        local i=0 choice
        for row in "${rows[@]}"; do
            IFS='|' read -r key label desc _ <<< "$row"
            i=$((i+1))
            if [ -n "$desc" ]; then
                printf '  %2d) %-28s %s\n' "$i" "$label" "($desc)" >&2
            else
                printf '  %2d) %s\n' "$i" "$label" >&2
            fi
        done
        [ "$i" -eq 0 ] && { echo "  （无可用选项，本菜单在 TUI 模式下为空）" >&2; return 0; }
        printf '请选择 [1-%d]（回车取消）: ' "$i" >&2
        # 回车/无效/EOF 均视为"取消"(返回非零)，与 GUI 分支 zenity 取消一致；
        # 调用方用 || return 0 / || exit 0 处理回退或退出，避免无输入时菜单死循环。
        read -r choice || return 1
        [[ "$choice" =~ ^[0-9]+$ ]] || return 1
        [ "$choice" -ge 1 ] && [ "$choice" -le "$i" ] || return 1
        IFS='|' read -r key label _ _ <<< "${rows[$((choice-1))]}"
        [ "$key" = __quit ] && dt_quit_set
        # 勾选行：从标签初始化状态 → 翻转选中行 → 状态文件回传（调用方重建行标签）
        local -A checked=()
        local _ck label2
        for row in "${rows[@]}"; do
            IFS='|' read -r _ck label2 _ <<< "$row"
            if [ "$needgui" = off ]; then
                checked[$_k]=1   # 禁用行不参与勾选，仅在渲染层灰显
            elif [[ "$label2" == '[x]'* || "$label2" == '☑'* || "$label2" == '[✓]'* ]]; then
                checked[$_ck]=1
            elif [[ "$label2" == '☐'* || "$label2" == '[ ]'* ]]; then
                checked[$_ck]=0
            fi
        done
        if [ -n "${checked[$key]:-}" ]; then
            checked[$key]=$(( 1 - checked[$key] ))
            local -a _done=()
            for _ck in "${!checked[@]}"; do
                [ "${checked[$_ck]}" = 1 ] && _done+=("$_ck")
            done
            dt_checked_write "${_done[@]}"
        fi
        echo "$key"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 执行完一个功能后停顿，给用户时间看输出，再回到菜单。
#   dt_run <脚本> [参数...]  —— 调用模块；打印成功/失败状态；等回车后返回
#   dt_pause [提示文本]      —— 只停顿（用于"查看配置"等只读操作）
# 只有 stdin 是终端时才等待，管道/CI/非交互环境不会卡住。
# 注意：dt_run 始终返回 0（失败只提示、不让 main.sh 的 set -e 退出），
#       调用方不需要再写 `|| true`。
# ---------------------------------------------------------------------------
dt_pause() { # [提示文本]
    [ -t 0 ] || return 0
    printf '\n%s' "${1:-按回车返回菜单…}" >&2
    read -r _ || true
    printf '\n' >&2
}

# 菜单循环里"流程型"动作执行完后调用：停顿一下让用户看结果再回菜单。
# 只在 TUI(GUI=none)下等回车；GUI 弹窗/非交互环境自动跳过。
dt_menu_pause() {
    [ "$GUI" = none ] || return 0
    dt_pause
}

# 内部实现: <附加提示> <脚本> [参数...]
_dt_run_impl() {
    local note="$1"; shift
    local rc=0 g="" y="" n=""
    if [ -t 2 ]; then
        g=$'\033[0;32m'; y=$'\033[0;33m'; n=$'\033[0m'
    fi
    bash "$@" || rc=$?
    # 用户从模块内选了"退出程序"：模块已写退出标志并 exit，程序马上要结束，
    # 不要再打"执行完成/按回车返回菜单"（父菜单循环顶部会 dt_quit_pending && exit 0）。
    dt_quit_pending && return 0
    if [ "$rc" -eq 0 ]; then
        printf '\n%s✅ 执行完成（退出码 0）%s\n' "$g" "$n" >&2
    else
        printf '\n%s⚠ 流程结束，退出码 %s（可能失败或被取消，请查看上面的输出）%s\n' \
            "$y" "$rc" "$n" >&2
    fi
    [ -n "$note" ] && printf '%s\n' "$note" >&2
    dt_pause
    return 0
}

dt_run() { # <脚本> [参数...]
    _dt_run_impl "" "$@"
}

dt_run_note() { # <附加提示> <脚本> [参数...]
    local note="$1"; shift
    _dt_run_impl "$note" "$@"
}

dt_ask_num() { # title text value min max step
    if [ "$GUI" = zenity ]; then
        zenity --scale --title="$1" --text="$2" --value="$3" \
            --min-value="$4" --max-value="$5" --step="$6" --width=480 2>/dev/null
    elif [ "$GUI" = kdialog ]; then
        kdialog --title "$1" --inputbox "$2 ($4-$5)" "$3" 2>/dev/null
    else
        local v
        printf '%s [%s]（%s-%s）: ' "$1" "$3" "$4" "$5" >&2
        read -r v || return 0
        [ -n "$v" ] || v="$3"
        echo "$v"
    fi
}

dt_ask_text() { # title text default_value
    if [ "$GUI" = zenity ]; then
        zenity --entry --title="$1" --text="$2" --entry-text="${3:-}" 2>/dev/null
    elif [ "$GUI" = kdialog ]; then
        kdialog --title "$1" --inputbox "$2" "${3:-}" 2>/dev/null
    else
        local v
        printf '%s' "$1" >&2
        [ -n "${3:-}" ] && printf ' [%s]' "$3" >&2
        printf ': ' >&2
        read -r v || return 0
        [ -n "$v" ] || v="${3:-}"
        echo "$v"
    fi
}

dt_confirm() {
    if [ "$GUI" = zenity ]; then
        zenity --question --title="确认" --text="$(printf '%b' "$1")" 2>/dev/null
    elif [ "$GUI" = kdialog ]; then
        kdialog --title "确认" --yesno "$(printf '%b' "$1")" 2>/dev/null
    else
        local ans
        printf '%b [y/N] ' "$1" >&2
        read -r ans || return 1
        case "${ans:-}" in y|Y|yes|YES|是) return 0 ;; *) return 1 ;; esac
    fi
}

dt_info() {
    if [ "$GUI" = zenity ]; then
        zenity --info --title="完成" --text="$(printf '%b' "$1")" 2>/dev/null || true
    elif [ "$GUI" = kdialog ]; then
        kdialog --title "完成" --msgbox "$(printf '%b' "$1")" 2>/dev/null || true
    else
        printf '%b\n' "$1"
    fi
}

dt_err_gui() {
    if [ "$GUI" = zenity ]; then
        zenity --error --title="错误" --text="$1" 2>/dev/null || true
    elif [ "$GUI" = kdialog ]; then
        kdialog --title "错误" --error "$1" 2>/dev/null || true
    else
        echo "错误: $1" >&2
    fi
}
