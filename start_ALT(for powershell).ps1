# start_ALT.ps1 - launches the StockFIH bridge and never closes without showing errors
try {
    Set-Location -LiteralPath $PSScriptRoot
    $server = Join-Path $PSScriptRoot 'server.ps1'
    if (-not (Test-Path -LiteralPath $server)) {
        throw "server.ps1 not found next to this script ($PSScriptRoot)"
    }

    # Use whichever PowerShell is running this script
    $psExe = (Get-Process -Id $PID).Path
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $server

    # Fallback: if the PowerShell bridge failed and Node.js is installed, use server.js
    if ($LASTEXITCODE -ne 0 -and (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-Host 'The PowerShell version failed, trying the Node.js version...'
        Start-Process 'http://localhost:8787'
        node (Join-Path $PSScriptRoot 'server.js')
    }
}
catch {
    Write-Host ''
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
}
finally {
    Read-Host 'Press Enter to close'
}