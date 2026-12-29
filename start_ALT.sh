#!/bin/bash
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
run_main() {
    cd -- "$SCRIPT_DIR" || { echo "Failed to change directory to $SCRIPT_DIR"; return 1; }
    SERVER_PS1="$SCRIPT_DIR/server.ps1"
    if [[ ! -f "$SERVER_PS1" ]]; then
        echo "server.ps1 not found next to this script ($SCRIPT_DIR)"
        return 1
    fi
    PS_EXE=""
    if command -v pwsh >/dev/null 2>&1; then
        PS_EXE="pwsh"
    elif command -v powershell.exe >/dev/null 2>&1; then
        PS_EXE="powershell.exe"
    fi
    PS_EXIT=1
    if [[ -n "$PS_EXE" ]]; then
        PS_TARGET="$SERVER_PS1"
        if command -v cygpath >/dev/null 2>&1; then
            PS_TARGET="$(cygpath -w "$SERVER_PS1")"
        fi
        "$PS_EXE" -NoProfile -ExecutionPolicy Bypass -File "$PS_TARGET"
        PS_EXIT=$?
    fi
    if [[ $PS_EXIT -ne 0 ]] && command -v node >/dev/null 2>&1; then
        echo 'The PowerShell version failed, trying the Node.js version...'
        URL='http://localhost:8787'
        if command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$URL" >/dev/null 2>&1 &
        elif command -v open >/dev/null 2>&1; then
            open "$URL" >/dev/null 2>&1 &
        elif command -v cmd.exe >/dev/null 2>&1; then
            cmd.exe /c start "" "$URL" >/dev/null 2>&1
        fi
        node "$SCRIPT_DIR/server.js"
    fi
}
ERR_MSG="$(run_main 2>&1 >/dev/tty)"
STATUS=$?
if [[ $STATUS -ne 0 ]]; then
    echo ""
    printf '\033[0;31mERROR: %s\033[0m\n' "$ERR_MSG"
fi
read -r -p 'Press Enter to close'