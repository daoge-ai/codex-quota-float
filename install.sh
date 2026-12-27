#!/bin/bash
# Install the pinned release in this user's Applications folder. No root required.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
version=v1.0.0
sha256='18ee61ada5d7f4706410a40480f5c16b9d9adac05bf1d47f9579ad47cad06f9d'
url="https://github.com/daoge-ai/codex-quota-float/releases/download/$version/CodexQuotaFloat.zip"
app="$HOME/Applications/CodexQuotaFloat.app"

case "${1:-}" in
    ""|--no-open) ;;
    *) echo "Usage: bash install.sh [--no-open]" >&2; exit 2 ;;
esac
if [[ "$(uname -s)" != Darwin || "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]]; then
    echo "需要 macOS 14 或更高版本。" >&2; exit 1
fi
if [[ "$EUID" == 0 ]]; then echo "请以普通用户运行，无需 sudo。" >&2; exit 1; fi
if [[ -e "$app" || -L "$app" ]]; then
    echo "已存在 ${app}，未覆盖。请先退出并移走旧版，再重试。" >&2; exit 1
fi
mkdir -p "$HOME/Applications"
work=$(mktemp -d "$HOME/Applications/.codex-quota-float.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --max-time 120 -o app.zip "$url"
printf '%s  app.zip\n' "$sha256" | shasum -a 256 -c -
ditto -x -k app.zip .
codesign --verify --deep --strict --all-architectures CodexQuotaFloat.app
test "$(plutil -extract CFBundleIdentifier raw CodexQuotaFloat.app/Contents/Info.plist)" = io.github.daoge-ai.codex-quota-float
mv -n CodexQuotaFloat.app "$app"
echo "已安装到 $app"
echo "请切回 Codex / ChatGPT 桌面应用查看。若未登录，请用 ChatGPT 账号登录 Codex 后重启悬浮窗。"
if [[ "${1:-}" != --no-open ]]; then open -g "$app"; fi
