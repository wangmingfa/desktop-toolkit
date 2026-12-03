#!/usr/bin/env bash
# =============================================================================
# chrome.sh —— Google Chrome 一键安装（添加官方软件源 → 包管理器安装）
#
# 不下载安装包：写入发行版官方 repo/apt 源，用 dnf/apt/pacman 安装、后续跟随
# 系统更新自动升级。发行版感知（Fedora / Ubuntu / Debian / Arch）：
#   - Fedora:       写 /etc/yum.repos.d/google-chrome.repo → dnf install
#   - Ubuntu/Debian: 加 GPG key + apt 源 → apt install
#   - Arch:         AUR google-chrome（优先用已装的 AUR helper，否则 makepkg）
#   - 其他:         诚实标注不支持，不静默失败
# =============================================================================
set -euo pipefail

DT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$DT_ROOT/lib/common.sh"
source "$DT_ROOT/lib/ui.sh"

log() { echo "  [chrome] $*"; }
err() { echo "  [chrome] 错误: $*" >&2; }

CH_NAME="google-chrome-stable"

ch_distro() {
    local id="" like=""
    # shellcheck disable=SC1091
    . /etc/os-release 2>/dev/null || true
    id="${ID:-}"; like="${ID_LIKE:-}"
    case "$id" in
        fedora|rhel|centos|rocky|almalinux) echo fedora; return 0 ;;
        ubuntu) echo ubuntu; return 0 ;;
        debian|linuxmint|pop) echo debian; return 0 ;;
        arch|manjaro|endeavouros|cachyos|garuda) echo arch; return 0 ;;
    esac
    case "$like" in
        *fedora*|*rhel*) echo fedora ; return 0 ;;
        *debian*|*ubuntu*) echo debian ; return 0 ;;
        *arch*) echo arch ; return 0 ;;
    esac
    echo other
}

ch_installed() { # → 0=已装
    local distro; distro=$(ch_distro)
    case "$distro" in
        fedora) rpm -q "$CH_NAME" >/dev/null 2>&1 ;;
        ubuntu|debian) dpkg -s "$CH_NAME" >/dev/null 2>&1 ;;
        arch) pacman -Q google-chrome >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

# ---------------------------------------------------------------------------
# 各发行版：加源 + 安装
# ---------------------------------------------------------------------------
ch_install_fedora() {
    local repo="/etc/yum.repos.d/google-chrome.repo"
    if [ ! -f "$repo" ]; then
        log "写入软件源 $repo ..."
        sudo tee "$repo" > /dev/null <<'EOF'
[google-chrome]
name=google-chrome
baseurl=http://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF
    else
        log "软件源已存在，跳过"
    fi
    log "安装 $CH_NAME（dnf 自动拉取源内最新版）..."
    sudo dnf install -y "$CH_NAME"
}

ch_install_debian() {
    log "导入 Google 签名 key ..."
    curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
        | sudo gpg --dearmor --yes -o /usr/share/keyrings/google-chrome.gpg
    log "写入 apt 源 ..."
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] http://dl.google.com/linux/chrome/deb/ stable main" \
        | sudo tee /etc/apt/sources.list.d/google-chrome.list > /dev/null
    log "apt update + install ..."
    sudo apt-get update -y
    sudo apt-get install -y "$CH_NAME"
}

ch_install_arch() {
    local helper=""
    for h in paru yay pikaur; do
        command -v "$h" >/dev/null 2>&1 && { helper="$h"; break; }
    done
    if [ -n "$helper" ]; then
        log "用 AUR helper ($helper) 安装 ..."
        "$helper" -S --needed --noconfirm google-chrome
        return 0
    fi
    log "未检测到 AUR helper，用 makepkg 从 AUR 构建 ..."
    local dir="$HOME/.cache/desktop-toolkit/google-chrome-aur"
    dt_clone https://aur.archlinux.org/google-chrome.git "$dir" || return 1
    ( cd "$dir" && makepkg -si --noconfirm )
}

ch_install() {
    local distro; distro=$(ch_distro)
    if ch_installed; then
        dt_info "Chrome 已安装，无需重复。\n后续升级跟随系统包管理器（dnf/apt/pacman）即可。"
        return 0
    fi
    if ! dt_confirm "安装 Google Chrome" "通过官方软件源安装 $CH_NAME（需 sudo）\n之后跟随系统更新自动升级。\n\n继续吗？"; then
        return 0
    fi
    case "$distro" in
        fedora) ch_install_fedora ;;
        ubuntu|debian) ch_install_debian ;;
        arch) ch_install_arch ;;
        *)
            err "发行版 $distro 暂不支持自动加源。\n请从 https://www.google.com/chrome 手动下载安装。"
            return 1
            ;;
    esac
    if ch_installed; then
        log "✅ Chrome 安装完成：$(google-chrome --version 2>/dev/null || echo "$CH_NAME")"
        log "   应用列表搜 Chrome 即可启动；卸载可在本菜单操作"
    else
        err "安装未完成"
        return 1
    fi
}

ch_uninstall() {
    local distro; distro=$(ch_distro)
    if ! ch_installed; then
        dt_info "Chrome 未安装。"
        return 0
    fi
    if ! dt_confirm "卸载 Chrome" "仅卸载浏览器本体，保留用户配置数据（~/.config/google-chrome）。\n\n继续吗？"; then
        return 0
    fi
    case "$distro" in
        fedora) sudo dnf remove -y "$CH_NAME" ;;
        ubuntu|debian) sudo apt-get remove -y "$CH_NAME" ;;
        arch) sudo pacman -R --noconfirm google-chrome ;;
    esac
    log "✅ 卸载完成（repo/apt 源保留，方便以后重装）"
}

ch_status() {
    local distro; distro=$(ch_distro)
    echo "  发行版: $distro"
    if ch_installed; then
        echo "  Chrome: ✓ 已装（$(google-chrome --version 2>/dev/null | head -1 || echo "$CH_NAME")）"
    else
        echo "  Chrome: ╳ 未安装"
    fi
    case "$distro" in
        fedora) [ -f /etc/yum.repos.d/google-chrome.repo ] && echo "  软件源: ✓ /etc/yum.repos.d/google-chrome.repo" || echo "  软件源: ╳ 未配置" ;;
        ubuntu|debian) [ -f /etc/apt/sources.list.d/google-chrome.list ] && echo "  软件源: ✓ /etc/apt/sources.list.d/google-chrome.list" || echo "  软件源: ╳ 未配置" ;;
        arch) echo "  来源: AUR" ;;
    esac
}

ch_menu() {
    while true; do
        local c
        c=$(dt_menu "Chrome 浏览器" \
            "发行版: $(ch_distro)｜加官方源后由包管理器安装，免手动下载" \
            "install|安装 Chrome|加官方软件源 → 包管理器安装（跟随系统更新）" \
            "uninstall|卸载|卸载本体，保留配置数据" \
            "back|← 返回|") || return 0
        case "$c" in
            __quit) exit 0 ;;
            back) return 0 ;;
            install) ch_install; dt_menu_pause ;;
            uninstall) ch_uninstall; dt_menu_pause ;;
        esac
    done
}

case "${1:-}" in
    status) ch_status ;;
    install) ch_install ;;
    uninstall) ch_uninstall ;;
    "") ch_menu ;;
    *) err "未知参数: $1（可用: status | install | uninstall）"; exit 1 ;;
esac
