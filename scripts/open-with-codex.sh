#!/bin/bash
# Optional user LaunchAgent. Install the app in ~/Applications before enabling.
set -euo pipefail
label="io.github.daoge-ai.codex-quota-float.follow"
plist="$HOME/Library/LaunchAgents/$label.plist"
app="$HOME/Applications/CodexQuotaFloat.app"
script="$app/Contents/Resources/open-with-codex.sh"
state="$HOME/Library/Application Support/CodexQuotaFloat/codex-launch-seen.txt"
domain="gui/$(id -u)"

case "${1:-}" in
    on)
        test -f "$script" || { echo "请先将 CodexQuotaFloat.app 安装至 ~/Applications。" >&2; exit 1; }
        mkdir -p "$(dirname "$plist")" "$(dirname "$state")"
        if [[ -e "$plist" || -L "$plist" ]]; then
            echo "启动项已存在；如要重设，请先运行 off。" >&2
            exit 1
        fi
        plutil -create xml1 "$plist"
        plutil -insert Label -string "$label" "$plist"
        plutil -insert ProgramArguments -array "$plist"
        plutil -insert ProgramArguments.0 -string /bin/bash "$plist"
        plutil -insert ProgramArguments.1 -string "$script" "$plist"
        plutil -insert ProgramArguments.2 -string check "$plist"
        plutil -insert RunAtLoad -bool YES "$plist"
        plutil -insert StartInterval -integer 10 "$plist"
        plutil -insert ProcessType -string Background "$plist"
        launchctl bootstrap "$domain" "$plist"
        echo "已启用随 Codex / ChatGPT 启动。"
        ;;
    off)
        if launchctl print "$domain/$label" >/dev/null 2>&1; then
            launchctl bootout "$domain/$label"
        fi
        rm -f "$plist" "$state"
        echo "已关闭随应用启动。"
        ;;
    check)
        pid=$(pgrep -f '^/Applications/(Codex|ChatGPT)\.app/Contents/MacOS/(Codex|ChatGPT)( |$)' | head -n 1 || true)
        if [[ -z "$pid" ]]; then rm -f "$state"; exit 0; fi
        key="$pid $(ps -p "$pid" -o lstart=)"
        if [[ -f "$state" && "$(cat "$state")" == "$key" ]]; then exit 0; fi
        if ! pgrep -x CodexQuotaFloat >/dev/null; then open -g "$app"; fi
        printf '%s\n' "$key" > "$state"
        ;;
    *) echo "用法：bash open-with-codex.sh on|off" >&2; exit 2 ;;
esac
