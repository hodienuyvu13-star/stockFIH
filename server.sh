#!/bin/bash
export LC_ALL=C
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
ROOT="$(dirname "$SELF")"
UCI_RE='^[a-h][1-8][a-h][1-8][qrbn]?$'
find_engine() {
    if [[ -n $STOCKFISH_PATH && -f $STOCKFISH_PATH ]]; then echo "$STOCKFISH_PATH"; return; fi
    local d f
    for d in "$ROOT" "$ROOT/stockfish" "$ROOT"/*[Ss]tockfish*/; do
        for f in "$d"/stockfish*; do
            [[ -f $f && ${f##*/} != *.* ]] || continue
            chmod +x "$f" 2>/dev/null
            echo "$f"; return
        done
    done
    command -v stockfish || { [[ -x /usr/games/stockfish ]] && echo /usr/games/stockfish; }
}
find_page() {
    local f last=
    for f in "$ROOT"/StockFIH_chess_engine*.html; do [[ -f $f ]] && last=$f; done
    if [[ -z $last ]]; then
        for f in "$ROOT"/*.html; do [[ -f $f ]] && { last=$f; break; }; done
    fi
    echo "$last"
}
send() { printf '%s\n' "$1" >&3; }
now_ms() { local t=${EPOCHREALTIME/[.,]/}; [[ -n $t ]] && echo $((t / 1000)) || date +%s%3N; }
read_line() {
    local t part
    printf -v t '%d.%03d' $(($1 / 1000)) $(($1 % 1000))
    LINE=
    IFS= read -r -t "$t" part <&4 || return 1
    LINE=${part%$'\r'}
}
engine_alive() { [[ -s $RUN/pid ]] && kill -0 "$(<"$RUN/pid")" 2>/dev/null; }
stop_engine() {
    [[ -s $RUN/pid ]] && kill "$(<"$RUN/pid")" 2>/dev/null
    rm -f "$RUN/pid"
}
wait_token() {
    local end=$(($(now_ms) + $2)) left
    while :; do
        left=$((end - $(now_ms)))
        ((left > 0)) || { ERR="Stockfish timed out waiting for $1"; return 1; }
        engine_alive || { ERR='Stockfish process ended unexpectedly'; return 1; }
        ((left > 500)) && left=500
        read_line "$left" || continue
        [[ $LINE == 'id name '* ]] && echo "${LINE:8}" > "$RUN/name"
        [[ $LINE == "$1" ]] && return 0
    done
}
start_engine() {
    if engine_alive; then
        send isready; wait_token readyok 10000 && return 0
        stop_engine
    fi
    while read_line 50; do :; done
    (cd "$(dirname "$ENGINE")" && exec "$ENGINE" <"$RUN/in" >"$RUN/out" 2>/dev/null 3>&- 4>&- 9>&-) &
    echo $! > "$RUN/pid"
    send uci
    wait_token uciok 20000 || { stop_engine; return 1; }
    send "setoption name Threads value $THREADS"
    send "setoption name Hash value $HASH_MB"
    send isready
    wait_token readyok 30000 || { stop_engine; return 1; }
}
search() {
    start_engine || return 1
    send "setoption name MultiPV value $MULTIPV"
    if ((ELO > 0)); then
        send 'setoption name UCI_LimitStrength value true'
        send "setoption name UCI_Elo value $ELO"
    else
        send 'setoption name UCI_LimitStrength value false'
    fi
    send "position startpos${MOVES:+ moves $MOVES}"
    local limit
    if ((DEPTH > 0)); then send "go depth $DEPTH"; limit=60000
    else send "go movetime $MOVETIME"; limit=$((MOVETIME + 5000)); fi
    local end=$(($(now_ms) + limit)) left stopped=0
    local kind= value=0 depth=0 idx move best
    local -a kinds=() values=() pvs=()
    while :; do
        left=$((end - $(now_ms)))
        if ((left <= 0)); then
            ((stopped)) && { ERR='Stockfish did not answer in time'; return 1; }
            send stop; stopped=1; end=$(($(now_ms) + 3000)); continue
        fi
        engine_alive || { ERR='Stockfish process ended unexpectedly'; return 1; }
        ((left > 500)) && left=500
        read_line "$left" || continue
        if [[ $LINE == 'info '* && ! $LINE =~ \ (lowerbound|upperbound) && $LINE =~ \ score\ (cp|mate)\ (-?[0-9]+) ]]; then
            kind=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]} idx=1 move=
            [[ $LINE =~ \ multipv\ ([0-9]+) ]] && idx=${BASH_REMATCH[1]}
            [[ $LINE =~ \ pv\ ([a-h][1-8][a-h][1-8][qrbn]?) ]] && move=${BASH_REMATCH[1]}
            kinds[idx]=$kind values[idx]=$value pvs[idx]=$move
            ((idx == 1)) && [[ $LINE =~ \ depth\ ([0-9]+) ]] && depth=${BASH_REMATCH[1]}
        elif [[ $LINE == bestmove* ]]; then
            read -r _ best _ <<< "$LINE"
            [[ $best =~ $UCI_RE ]] || best=
            break
        fi
    done
    local items=() i
    for i in "${!kinds[@]}"; do
        items+=("$(jq -nc --arg k "${kinds[i]}" --argjson v "${values[i]}" --arg m "${pvs[i]}" \
            '{cp: (if $k=="cp" then $v else null end), mate: (if $k=="mate" then $v else null end), move: (if $m=="" then null else $m end)}')")
    done
    [[ -n ${kinds[1]} ]] && kind=${kinds[1]} value=${values[1]}
    local joined; joined=$(IFS=,; echo "${items[*]}")
    RESULT=$(jq -nc --arg b "$best" --arg k "$kind" --argjson v "$value" --argjson d "$depth" --argjson l "[$joined]" \
        '{bestmove: (if $b=="" then null else $b end), cp: (if $k=="cp" then $v else null end), mate: (if $k=="mate" then $v else null end), depth: $d, lines: $l}')
}
CORS=$'Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\n'
head_() {
    printf 'HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n%s\r\n' "$1" "$2" "$3" "$4"
}
send_json() { head_ "$1" application/json ${#2} "$CORS"; printf '%s' "$2"; }
send_text() { head_ "$1" 'text/plain; charset=utf-8' ${#2}; printf '%s' "$2"; }
send_file() { head_ '200 OK' "$2" "$(($(wc -c < "$1")))" "$3"; cat -- "$1"; }
send_err()  { send_json "$1" "$(jq -nc --arg e "$2" '{error: $e}')"; }
parse_body() {
    local out
    out=$(jq -er --arg re "$UCI_RE" '
        def clamp(lo; hi): tonumber | round | if . < lo then lo elif . > hi then hi else . end;
        def opt(lo; hi; d): if . and . != 0 then clamp(lo; hi) else d end;
        (.moves | if . == null then [] elif type == "array" then . else [.] end) as $m
        | if ($m | length) > 800 or ($m | all(type == "string" and test($re)) | not) then error("bad") else . end
        | "\(.movetime | opt(20; 60000; 1000)) \(.depth | opt(1; 40; 0)) \(.elo | opt(1320; 3190; 0)) \(.multipv | opt(1; 3; 1)) \($m | join(" "))"
    ' <<< "$1" 2>/dev/null) || return 1
    read -r MOVETIME DEPTH ELO MULTIPV MOVES <<< "$out"
}
handle() {
    local method target path header len=0 body= page
    IFS=' ' read -r -t 10 method target _ || return
    while IFS= read -r -t 10 header; do
        header=${header%$'\r'}
        [[ -z $header ]] && break
        [[ ${header,,} =~ ^content-length:\ *([0-9]+) ]] && len=$((10#${BASH_REMATCH[1]}))
    done
    path=${target%%\?*}
    exec 3<>"$RUN/in" 4<>"$RUN/out" 9>"$RUN/lock"
    case "$method $path" in
        OPTIONS\ *) head_ '204 No Content' text/plain 0 "$CORS" ;;
        'GET /'|'GET /index.html')
            page=$(find_page)
            if [[ -n $page ]]; then send_file "$page" 'text/html; charset=utf-8'
            else send_text '404 Not Found' 'No chess HTML file found next to server.sh'; fi ;;
        'GET /api/status')
            if [[ -z $ENGINE ]]; then
                send_json '200 OK' '{"ok":false,"error":"Stockfish executable not found. Put the stockfish folder next to server.sh."}'
                return
            fi
            flock 9
            if start_engine; then
                send_json '200 OK' "$(jq -nc --arg n "$(cat "$RUN/name" 2>/dev/null || echo Stockfish)" --argjson t "$THREADS" --argjson h "$HASH_MB" \
                    '{ok: true, name: $n, threads: $t, hashMb: $h, eloMin: 1320, eloMax: 3190}')"
            else
                send_json '200 OK' "$(jq -nc --arg e "Could not start Stockfish: $ERR" '{ok: false, error: $e}')"
            fi ;;
        'POST /api/go')
            [[ -n $ENGINE ]] || { send_err '503 Service Unavailable' 'Stockfish executable not found'; return; }
            ((len > 0 && len <= 65536)) && body=$(timeout 10 head -c "$len")
            parse_body "$body" || { send_err '400 Bad Request' 'Bad request'; return; }
            flock 9
            if search; then send_json '200 OK' "$RESULT"
            else stop_engine; send_err '500 Internal Server Error' "$ERR"; fi ;;
        'GET /textures/'*)
            local rel full tex type=
            rel=${path#/}; rel=${rel//\\/}; printf -v rel '%b' "${rel//%/\\x}"
            full=$(realpath -e -- "$ROOT/$rel" 2>/dev/null)
            tex=$(realpath -m -- "$ROOT/textures")
            case ${full,,} in
                *.svg) type=image/svg+xml ;; *.png) type=image/png ;;
                *.webp) type=image/webp ;; *.jpg|*.jpeg) type=image/jpeg ;;
            esac
            if [[ -n $type && -f $full && $full == "$tex"/* ]]; then send_file "$full" "$type" $'Cache-Control: no-cache\r\n'
            else send_text '404 Not Found' 'Not found'; fi ;;
        *) send_text '404 Not Found' 'Not found' ;;
    esac
}
if [[ $1 == --handle ]]; then handle; exit 0; fi
for c in socat jq flock realpath; do
    command -v "$c" >/dev/null || { echo "Missing '$c'. Try: sudo apt install socat jq"; exit 1; }
done
PORT=${PORT:-8787}
cpus=$(($(nproc) - 1)); ((cpus > 8)) && cpus=8; ((cpus < 1)) && cpus=1
export THREADS=${THREADS:-$cpus} HASH_MB=${HASH_MB:-256}
export ENGINE="$(find_engine)"
export RUN="$(mktemp -d /tmp/stockfih.XXXXXX)"
mkfifo "$RUN/in" "$RUN/out"
exec 3<>"$RUN/in" 4<>"$RUN/out"
printf '#!/usr/bin/env bash\nexec bash %q --handle\n' "$SELF" > "$RUN/handle"
chmod +x "$RUN/handle"
cleanup() { [[ -n $SERVER ]] && kill "$SERVER" 2>/dev/null; stop_engine; rm -rf "$RUN"; }
trap cleanup EXIT
trap 'exit 0' INT TERM HUP
socat "TCP-LISTEN:$PORT,bind=127.0.0.1,reuseaddr,fork" "EXEC:$RUN/handle" 3>&- 4>&- &
SERVER=$!
sleep 0.3
kill -0 "$SERVER" 2>/dev/null || { echo "Could not start the server on port $PORT. Is another copy already running?"; exit 1; }
echo "StockFIH bridge running at http://localhost:$PORT"
if [[ -n $ENGINE ]]; then echo "Stockfish: $ENGINE"
else echo 'NOTE: Stockfish not found (looked next to this script, in ./stockfish and on PATH). The built-in engine still works.'; fi
echo "Threads: $THREADS, Hash: $HASH_MB MB"
echo 'Press Ctrl+C to stop.'
if command -v wslview >/dev/null; then wslview "http://localhost:$PORT/" >/dev/null 2>&1 &
elif command -v xdg-open >/dev/null; then xdg-open "http://localhost:$PORT/" >/dev/null 2>&1 &
fi
wait "$SERVER"
