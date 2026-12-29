# StockFIH bridge (PowerShell edition).
# Runs the Stockfish .exe and serves the chess page. Nothing to install on Windows 10/11.
# Start it with start.bat (or: powershell -ExecutionPolicy Bypass -File server.ps1)
#
# Optional environment variables: PORT, STOCKFISH_PATH, THREADS, HASH_MB

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }

$Port = 8787
if ($env:PORT) { $Port = [int]$env:PORT }
$Threads = [Math]::Max(1, [Math]::Min(8, [Environment]::ProcessorCount - 1))
if ($env:THREADS) { $Threads = [int]$env:THREADS }
$HashMb = 256
if ($env:HASH_MB) { $HashMb = [int]$env:HASH_MB }

$script:proc = $null
$script:pendingRead = $null
$script:engineName = 'Stockfish'

# ---------- locate files ----------
function Find-Engine {
    if ($env:STOCKFISH_PATH -and (Test-Path $env:STOCKFISH_PATH)) { return $env:STOCKFISH_PATH }
    $dirs = @($Root, (Join-Path $Root 'stockfish'))
    $subs = Get-ChildItem -Path $Root -Directory -ErrorAction SilentlyContinue
    foreach ($s in $subs) {
        if ($s.Name -like '*stockfish*') { $dirs += $s.FullName }
    }
    foreach ($d in $dirs) {
        if (Test-Path $d) {
            $f = Get-ChildItem -Path $d -Filter 'stockfish*.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { return $f.FullName }
        }
    }
    return $null
}

function Find-Page {
    $f = Get-ChildItem -Path $Root -Filter 'StockFIH_chess_engine*.html' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
    if (-not $f) { $f = Get-ChildItem -Path $Root -Filter '*.html' -File -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if ($f) { return $f.FullName }
    return $null
}

$ExePath = Find-Engine

# Files from a downloaded zip can be flagged as "blocked" by Windows; clear that flag.
try {
    Get-ChildItem -Path $Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
} catch { }

# ---------- Stockfish process (UCI) ----------
$script:stdinWriter = $null

function Send-Engine([string]$cmd) {
    $script:stdinWriter.WriteLine($cmd)
    $script:stdinWriter.Flush()
}

function Read-EngineLine([int]$timeoutMs) {
    if ($null -eq $script:pendingRead) {
        $script:pendingRead = $script:proc.StandardOutput.ReadLineAsync()
    }
    $done = $script:pendingRead.Wait($timeoutMs)
    if ($done) {
        $line = $script:pendingRead.Result
        $script:pendingRead = $null
        if ($null -eq $line) { return @{ status = 'eof'; line = $null } }
        return @{ status = 'ok'; line = $line }
    }
    return @{ status = 'timeout'; line = $null }
}

function Wait-Token([string]$token, [int]$timeoutMs) {
    $deadline = [DateTime]::UtcNow.AddMilliseconds($timeoutMs)
    while ($true) {
        $span = $deadline - [DateTime]::UtcNow
        $left = [int]$span.TotalMilliseconds
        if ($left -le 0) { throw "Stockfish timed out waiting for $token" }
        $r = Read-EngineLine $left
        if ($r.status -eq 'eof') { throw 'Stockfish process ended unexpectedly' }
        if ($r.status -eq 'ok') {
            $line = [string]$r.line
            if ($line.StartsWith('id name ')) { $script:engineName = $line.Substring(8).Trim() }
            if ($line.Trim() -eq $token) { return }
        }
    }
}

function Stop-Engine {
    try {
        if ($script:stdinWriter) { $script:stdinWriter.Dispose() }
    } catch { }
    try {
        if ($script:proc -and -not $script:proc.HasExited) { $script:proc.Kill() }
    } catch { }
    $script:stdinWriter = $null
    $script:proc = $null
    $script:pendingRead = $null
}

function Start-Engine {
    if ($script:proc -and -not $script:proc.HasExited) { return }
    $script:proc = $null
    $script:pendingRead = $null
    $script:stdinWriter = $null

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ExePath
    $psi.WorkingDirectory = Split-Path -Parent $ExePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = $utf8NoBom

    $script:proc = [System.Diagnostics.Process]::Start($psi)
    $script:stdinWriter = New-Object System.IO.StreamWriter($script:proc.StandardInput.BaseStream, $utf8NoBom)

    try {
        Send-Engine 'uci'
        Wait-Token 'uciok' 20000
        Send-Engine ('setoption name Threads value ' + $Threads)
        Send-Engine ('setoption name Hash value ' + $HashMb)
        Send-Engine 'isready'
        Wait-Token 'readyok' 30000
    } catch {
        Stop-Engine
        throw
    }
}

function Invoke-Search($moves, [int]$movetime, [int]$depth, [int]$elo, [int]$multipv) {
    Start-Engine
    if ($multipv -lt 1) { $multipv = 1 }
    Send-Engine ('setoption name MultiPV value ' + $multipv)
    if ($elo -gt 0) {
        Send-Engine 'setoption name UCI_LimitStrength value true'
        Send-Engine ('setoption name UCI_Elo value ' + $elo)
    } else {
        Send-Engine 'setoption name UCI_LimitStrength value false'
    }
    $pos = 'position startpos'
    if ($moves.Count -gt 0) { $pos = $pos + ' moves ' + ($moves -join ' ') }
    Send-Engine $pos
    if ($depth -gt 0) {
        Send-Engine ('go depth ' + $depth)
        $limit = 60000
    } else {
        Send-Engine ('go movetime ' + $movetime)
        $limit = $movetime + 5000
    }

    $deadline = [DateTime]::UtcNow.AddMilliseconds($limit)
    $stopSent = $false
    $kind = ''
    $value = 0
    $d = 0
    $lines = @{}
    while ($true) {
        $span = $deadline - [DateTime]::UtcNow
        $left = [int]$span.TotalMilliseconds
        if ($left -le 0) {
            if (-not $stopSent) {
                Send-Engine 'stop'
                $stopSent = $true
                $deadline = [DateTime]::UtcNow.AddMilliseconds(3000)
                continue
            }
            throw 'Stockfish did not answer in time'
        }
        $r = Read-EngineLine $left
        if ($r.status -eq 'eof') { throw 'Stockfish process ended unexpectedly' }
        if ($r.status -eq 'timeout') { continue }
        $line = [string]$r.line

        if ($line.StartsWith('info ') -and ($line -notmatch ' (lowerbound|upperbound)') -and ($line -match ' score (cp|mate) (-?\d+)')) {
            $kind = $Matches[1]
            $value = [int]$Matches[2]
            $pvIdx = 1
            if ($line -match ' multipv (\d+)') { $pvIdx = [int]$Matches[1] }
            $pvMove = ''
            if ($line -match ' pv ([a-h][1-8][a-h][1-8][qrbn]?)') { $pvMove = $Matches[1] }
            $lines[$pvIdx] = @{ kind = $kind; value = $value; move = $pvMove }
            if ($pvIdx -eq 1) {
                if ($line -match ' depth (\d+)') { $d = [int]$Matches[1] }
            }
        } elseif ($line.StartsWith('bestmove')) {
            $parts = $line.Split(' ')
            $bm = ''
            if ($parts.Length -gt 1 -and $parts[1] -cmatch '^[a-h][1-8][a-h][1-8][qrbn]?$') { $bm = $parts[1] }
            $topKind = $kind
            $topValue = $value
            if ($lines.ContainsKey(1)) {
                $topKind = $lines[1].kind
                $topValue = $lines[1].value
            }
            return @{ bestmove = $bm; kind = $topKind; value = $topValue; depth = $d; lines = $lines }
        }
    }
}

# ---------- helpers ----------
$UciMove = '^[a-h][1-8][a-h][1-8][qrbn]?$'

function Convert-Body([string]$text) {
    $b = $null
    try { $b = $text | ConvertFrom-Json } catch { return $null }
    if ($null -eq $b) { return $null }
    $moves = @($b.moves)
    if ($moves.Count -gt 800) { return $null }
    foreach ($m in $moves) {
        if (($m -isnot [string]) -or ($m -cnotmatch $UciMove)) { return $null }
    }
    $depth = 0
    if ($b.depth) { $depth = [Math]::Min(40, [Math]::Max(1, [int]$b.depth)) }
    $movetime = 1000
    if ($b.movetime) { $movetime = [Math]::Min(60000, [Math]::Max(20, [int]$b.movetime)) }
    $elo = 0
    if ($b.elo) { $elo = [Math]::Min(3190, [Math]::Max(1320, [int]$b.elo)) }
    $multipv = 1
    if ($b.multipv) { $multipv = [Math]::Min(3, [Math]::Max(1, [int]$b.multipv)) }
    return @{ moves = $moves; depth = $depth; movetime = $movetime; elo = $elo; multipv = $multipv }
}

function Esc([string]$s) {
    if ($null -eq $s) { return '' }
    $t = $s.Replace('\', '\\').Replace('"', '\"')
    return ($t -replace '[\x00-\x1f]', ' ')
}

function Add-Cors($res) {
    $res.Headers.Set('Access-Control-Allow-Origin', '*')
    $res.Headers.Set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
    $res.Headers.Set('Access-Control-Allow-Headers', 'Content-Type')
    $res.Headers.Set('Access-Control-Allow-Private-Network', 'true')
}

function Send-Bytes($res, [int]$code, [string]$ctype, [byte[]]$bytes) {
    $res.StatusCode = $code
    $res.ContentType = $ctype
    $res.ContentLength64 = $bytes.Length
    if ($bytes.Length -gt 0) { $res.OutputStream.Write($bytes, 0, $bytes.Length) }
    $res.Close()
}

function Send-Empty($res, [int]$code) {
    $res.StatusCode = $code
    $res.ContentLength64 = 0
    $res.Close()
}

function Send-Json($res, [int]$code, [string]$json) {
    Add-Cors $res
    Send-Bytes $res $code 'application/json' ([System.Text.Encoding]::UTF8.GetBytes($json))
}

function Send-Text($res, [int]$code, [string]$text) {
    Send-Bytes $res $code 'text/plain; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes($text))
}

$Mime = @{ '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.webp' = 'image/webp'; '.jpg' = 'image/jpeg'; '.jpeg' = 'image/jpeg' }
$TexDir = [System.IO.Path]::GetFullPath((Join-Path $Root 'textures')) + [System.IO.Path]::DirectorySeparatorChar

function Handle-Request($ctx) {
    $req = $ctx.Request
    $res = $ctx.Response
    $path = $req.Url.AbsolutePath
    $method = $req.HttpMethod

    if ($method -eq 'OPTIONS') {
        Add-Cors $res
        Send-Empty $res 204
        return
    }

    if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
        $page = Find-Page
        if (-not $page) { Send-Text $res 404 'No chess HTML file found next to server.ps1'; return }
        Send-Bytes $res 200 'text/html; charset=utf-8' ([System.IO.File]::ReadAllBytes($page))
        return
    }

    if ($method -eq 'GET' -and $path -eq '/api/status') {
        if (-not $ExePath) {
            Send-Json $res 200 '{"ok":false,"error":"Stockfish executable not found. Put the stockfish folder next to server.ps1."}'
            return
        }
        try {
            Start-Engine
            $j = '{"ok":true,"name":"' + (Esc $script:engineName) + '","threads":' + $Threads + ',"hashMb":' + $HashMb + ',"eloMin":1320,"eloMax":3190}'
            Send-Json $res 200 $j
        } catch {
            Send-Json $res 200 ('{"ok":false,"error":"Could not start Stockfish: ' + (Esc $_.Exception.Message) + '"}')
        }
        return
    }

    if ($method -eq 'POST' -and $path -eq '/api/go') {
        if (-not $ExePath) { Send-Json $res 503 '{"error":"Stockfish executable not found"}'; return }
        $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
        $body = $reader.ReadToEnd()
        $reader.Close()
        $p = Convert-Body $body
        if ($null -eq $p) { Send-Json $res 400 '{"error":"Bad request"}'; return }
        try {
            $r = Invoke-Search $p.moves $p.movetime $p.depth $p.elo $p.multipv
            $bmJson = 'null'
            if ($r.bestmove) { $bmJson = '"' + $r.bestmove + '"' }
            $cpJson = 'null'
            $mateJson = 'null'
            if ($r.kind -eq 'cp') { $cpJson = [string]$r.value }
            if ($r.kind -eq 'mate') { $mateJson = [string]$r.value }
            $lineItems = @()
            foreach ($key in ($r.lines.Keys | Sort-Object)) {
                $ln = $r.lines[$key]
                $lcp = 'null'
                $lmate = 'null'
                if ($ln.kind -eq 'cp') { $lcp = [string]$ln.value }
                if ($ln.kind -eq 'mate') { $lmate = [string]$ln.value }
                $lmv = 'null'
                if ($ln.move) { $lmv = '"' + $ln.move + '"' }
                $lineItems += ('{"cp":' + $lcp + ',"mate":' + $lmate + ',"move":' + $lmv + '}')
            }
            $linesJson = '[' + ($lineItems -join ',') + ']'
            Send-Json $res 200 ('{"bestmove":' + $bmJson + ',"cp":' + $cpJson + ',"mate":' + $mateJson + ',"depth":' + $r.depth + ',"lines":' + $linesJson + '}')
        } catch {
            Stop-Engine
            Send-Json $res 500 ('{"error":"' + (Esc $_.Exception.Message) + '"}')
        }
        return
    }

    if ($method -eq 'GET' -and $path.StartsWith('/textures/')) {
        $full = ''
        try {
            $rel = [System.Uri]::UnescapeDataString($path.Substring(1)).Replace('/', [string][System.IO.Path]::DirectorySeparatorChar)
            $full = [System.IO.Path]::GetFullPath((Join-Path $Root $rel))
        } catch { }
        $ext = ''
        if ($full) { $ext = [System.IO.Path]::GetExtension($full).ToLower() }
        if ($full -and $full.StartsWith($TexDir, [System.StringComparison]::OrdinalIgnoreCase) -and $Mime.ContainsKey($ext) -and (Test-Path -LiteralPath $full -PathType Leaf)) {
            $res.Headers.Set('Cache-Control', 'no-cache')
            Send-Bytes $res 200 $Mime[$ext] ([System.IO.File]::ReadAllBytes($full))
        } else {
            Send-Text $res 404 'Not found'
        }
        return
    }

    Send-Text $res 404 'Not found'
}

# ---------- start ----------
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add('http://localhost:' + $Port + '/')
try {
    $listener.Start()
} catch {
    Write-Host ('Could not start the server on port ' + $Port + ': ' + $_.Exception.Message)
    Write-Host 'Is another copy already running? Close it and try again.'
    exit 1
}

Write-Host ('StockFIH bridge running at http://localhost:' + $Port)
if ($ExePath) {
    Write-Host ('Stockfish: ' + $ExePath)
} else {
    Write-Host 'NOTE: Stockfish .exe not found (looked next to this script and in .\stockfish). The built-in engine still works.'
}
Write-Host ('Threads: ' + $Threads + ', Hash: ' + $HashMb + ' MB')
Write-Host 'Close this window (or press Ctrl+C) to stop.'

try { Start-Process ('http://localhost:' + $Port + '/') } catch { }

try {
    while ($listener.IsListening) {
        $task = $listener.GetContextAsync()
        while (-not $task.Wait(500)) { }
        $ctx = $task.Result
        try {
            Handle-Request $ctx
        } catch {
            try { Send-Json $ctx.Response 500 ('{"error":"' + (Esc $_.Exception.Message) + '"}') } catch { }
        }
    }
} finally {
    Stop-Engine
    $listener.Close()
}
