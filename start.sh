#!/bin/bash
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
command -v pwsh >/dev/null 2>&1
if command -v pwsh.exe >/dev/null 2>&1; then
    pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "$SCRIPT_DIR/server.ps1"
else
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$SCRIPT_DIR/server.ps1"
fi
if [ $? -ne 0 ]; then
    if command -v node >/dev/null 2>&1; then
        echo ""
        echo "The PowerShell version failed, trying the Node.js version..."
        start "" "http://localhost:8787"
        node "$SCRIPT_DIR/server.js"
    fi
fi
read -n 1 -s -r -p "Press any key to continue . . ."
echo ""