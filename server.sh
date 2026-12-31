#!/bin/bash

now_ms() {
    local t=${EPOCHREALTIME/[.,]/}
    echo $((t / 1000))
}

find_engine() {
    if [[ -n $STOCKFISH_PATH && -f $STOCKFISH_PATH ]]; then
        realpath "$STOCKFISH_PATH"
        return
    fi
    local d f
    for d in "$ROOT" "$ROOT/stockfish" "$ROOT"/*[Ss]tockfish*/; do
        for f in "$d"/[Ss]tockfish*.[Ee][Xx][Ee]; do
            if [[ -f $f ]]; then
                realpath "$f"
                return
            fi
        done
    done
}

find_page() {
    local f page=""
    for f in "$ROOT"/StockFIH_chess_engine*.html; do
        [[ -f $f ]] && page=$f
    done
    if [[ -z $page ]]; then
        for f in "$ROOT"/*.html; do
            [[ -f $f ]] && { page=$f; break; }
        done
    fi
    echo "$page"
}

send_engine() {
    printf '%s\n' "$1" >&4
}

engine_alive() {
    local pid
    [[ -s $RUN/pid ]] && read -r pid < "$RUN/pid" && kill -0 "$pid" 2>/dev/null
}

read_engine_line() {
    local deadline=$(($(now_ms) + $1)) part="" buf=""
    LINE=""
    while (($(now_ms) < deadline)); do
        if IFS= read -r -t 0.1 part <&5; then
            LINE=$buf$part
            LINE=${LINE%$'\r'}
            return 0
        fi
        buf+=$part
        engine_alive || return 2
    done
    return 1
}

wait_token() {
    local token=$1 deadline=$(($(now_ms) + $2)) left
    while true; do
        left=$((deadline - $(now_ms)))
        ((left > 0)) || { ERR="Stockfish timed out waiting for $token"; return 1; }
        read_engine_line "$left"
        case $? in
            2) ERR="Stockfish process ended unexpectedly"; return 1 ;;
            0)
                [[ $LINE == "id name "* ]] && printf '%s\n' "${LINE:8}" > "$RUN/name"
                [[ $LINE == "$token" ]] && return 0
                ;;
        esac
    done
}

stop_engine() {
    local file pid
    for file in "$RUN/pid" "$RUN/feeder"; do
        if [[ -s $file ]] && read -r pid < "$file"; then
            kill "$pid" 2>/dev/null
        fi
        rm -f "$file"
    done
}

drain_engine() {
    local junk
    while IFS= read -r -t 0.05 junk <&5; do :; done
}

start_engine() {
    if engine_alive; then
        send_engine stop
        send_engine isready
        wait_token readyok 30000 && return 0
        stop_engine
    fi
    stop_engine
    drain_engine
    (
        cd "$(dirname "$EXE")" || exit 1
        exec "$EXE" \
            < <(echo "$BASHPID" > "$RUN/feeder"; exec cat 0<> "$RUN/in" 2>/dev/null 4>&- 5>&- 9>&-) \
            > >(exec cat >> "$RUN/out" 2>/dev/null 4>&- 5>&- 9>&-) \
            2> "$RUN/err" 4>&- 5>&- 9>&-
    ) &
    echo $! > "$RUN/pid"
    send_engine uci
    if ! wait_token uciok 20000; then
        [[ -s $RUN/err ]] && ERR+=": $(tr '\r\n' '  ' < "$RUN/err" | head -c 300)"
        stop_engine
        return 1
    fi
    send_engine "setoption name Threads value $THREADS"
    send_engine "setoption name Hash value $HASH_MB"
    send_engine isready
    wait_token readyok 30000 || { stop_engine; return 1; }
}

run_search() {
    local depth=$1 movetime=$2 elo=$3 multipv=$4 moves=$5
    local limit deadline left stop_sent=0 kind="" value="" d=0 idx move best
    local -a lkind lvalue lmove
    start_engine || return 1
    send_engine "setoption name MultiPV value $multipv"
    if ((elo > 0)); then
        send_engine "setoption name UCI_LimitStrength value true"
        send_engine "setoption name UCI_Elo value $elo"
    else
        send_engine "setoption name UCI_LimitStrength value false"
    fi
    send_engine "position startpos${moves:+ moves $moves}"
    if ((depth > 0)); then
        send_engine "go depth $depth"
        limit=60000
    else
        send_engine "go movetime $movetime"
        limit=$((movetime + 5000))
    fi
    deadline=$(($(now_ms) + limit))
    while true; do
        left=$((deadline - $(now_ms)))
        if ((left <= 0)); then
            if ((!stop_sent)); then
                send_engine stop
                stop_sent=1
                deadline=$(($(now_ms) + 3000))
                continue
            fi
            ERR="Stockfish did not answer in time"
            return 1
        fi
        read_engine_line "$left"
        case $? in
            2) ERR="Stockfish process ended unexpectedly"; return 1 ;;
            1) continue ;;
        esac
        if [[ $LINE == "info "* && ! $LINE =~ \ (lowerbound|upperbound) && $LINE =~ \ score\ (cp|mate)\ (-?[0-9]+) ]]; then
            kind=${BASH_REMATCH[1]}
            value=${BASH_REMATCH[2]}
            idx=1
            [[ $LINE =~ \ multipv\ ([0-9]+) ]] && idx=${BASH_REMATCH[1]}
            move=""
            [[ $LINE =~ \ pv\ ([a-h][1-8][a-h][1-8][qrbn]?) ]] && move=${BASH_REMATCH[1]}
            lkind[idx]=$kind
            lvalue[idx]=$value
            lmove[idx]=$move
            if ((idx == 1)) && [[ $LINE =~ \ depth\ ([0-9]+) ]]; then
                d=${BASH_REMATCH[1]}
            fi
        elif [[ $LINE == bestmove* ]]; then
            read -r _ best _ <<< "$LINE"
            [[ $best =~ ^[a-h][1-8][a-h][1-8][qrbn]?$ ]] || best=""
            if [[ -n ${lkind[1]} ]]; then
                kind=${lkind[1]}
                value=${lvalue[1]}
            fi
            local items="" i cp mate mv
            for i in "${!lkind[@]}"; do
                cp=null mate=null mv=null
                [[ ${lkind[i]} == cp ]] && cp=${lvalue[i]}
                [[ ${lkind[i]} == mate ]] && mate=${lvalue[i]}
                [[ -n ${lmove[i]} ]] && mv="\"${lmove[i]}\""
                items+="${items:+,}{\"cp\":$cp,\"mate\":$mate,\"move\":$mv}"
            done
            cp=null mate=null mv=null
            [[ $kind == cp ]] && cp=$value
            [[ $kind == mate ]] && mate=$value
            [[ -n $best ]] && mv="\"$best\""
            RESULT="{\"bestmove\":$mv,\"cp\":$cp,\"mate\":$mate,\"depth\":$d,\"lines\":[$items]}"
            return 0
        fi
    done
}

parse_body() {
    jq -er '
        def num($k; $lo; $hi; $def):
            if (.[$k] // 0) == 0 then $def
            else .[$k] | tonumber | round | [., $lo] | max | [., $hi] | min end;
        if type != "object" then error("bad") else . end
        | (.moves | if type == "array" then . else [.] end) as $m
        | if ($m | length) > 800 or any($m[]; type != "string" or (test("\\A[a-h][1-8][a-h][1-8][qrbn]?\\z") | not))
          then error("bad") else . end
        | "\(num("depth"; 1; 40; 0)) \(num("movetime"; 20; 60000; 1000)) \(num("elo"; 1320; 3190; 0)) \(num("multipv"; 1; 3; 1)) \($m | join(" "))"
    ' 2>/dev/null
}

json_string() {
    jq -cn --arg s "$1" '$s'
}

reason() {
    case $1 in
        200) echo OK ;;
        204) echo "No Content" ;;
        400) echo "Bad Request" ;;
        404) echo "Not Found" ;;
        500) echo "Internal Server Error" ;;
        503) echo "Service Unavailable" ;;
    esac
}

head_out() {
    printf 'HTTP/1.1 %s %s\r\nContent-Length: %s\r\nConnection: close\r\n' "$1" "$(reason "$1")" "$2"
}

cors() {
    printf 'Access-Control-Allow-Origin: *\r\n'
    printf 'Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n'
    printf 'Access-Control-Allow-Headers: Content-Type\r\n'
    printf 'Access-Control-Allow-Private-Network: true\r\n'
}

send_json() {
    local LC_ALL=C
    head_out "$1" "${#2}"
    cors
    printf 'Content-Type: application/json\r\n\r\n%s' "$2"
}

send_text() {
    local LC_ALL=C
    head_out "$1" "${#2}"
    printf 'Content-Type: text/plain; charset=utf-8\r\n\r\n%s' "$2"
}

send_file() {
    head_out 200 "$(wc -c < "$1")"
    printf 'Content-Type: %s\r\n' "$2"
    [[ -n $3 ]] && printf 'Cache-Control: %s\r\n' "$3"
    printf '\r\n'
    cat "$1"
}

open_engine_pipes() {
    exec 4<> "$RUN/in" 5<> "$RUN/out" 9> "$RUN/lock"
    flock 9
}

handle_request() {
    local method target path header length=0 body="" parsed page full mime name
    local depth movetime elo multipv moves
    IFS=' ' read -r -t 10 method target _ || return
    while IFS= read -r -t 10 header; do
        header=${header%$'\r'}
        [[ -z $header ]] && break
        [[ ${header,,} =~ ^content-length:[[:space:]]*([0-9]{1,7}) ]] && length=$((10#${BASH_REMATCH[1]}))
    done
    path=${target%%\?*}

    if [[ $method == OPTIONS ]]; then
        head_out 204 0
        cors
        printf '\r\n'
    elif [[ $method == GET && ($path == / || $path == /index.html) ]]; then
        page=$(find_page)
        if [[ -z $page ]]; then
            send_text 404 "No chess HTML file found next to server.sh"
        else
            send_file "$page" "text/html; charset=utf-8"
        fi
    elif [[ $method == GET && $path == /api/status ]]; then
        if [[ -z $EXE ]]; then
            send_json 200 '{"ok":false,"error":"Stockfish executable not found. Put the stockfish folder next to server.sh."}'
            return
        fi
        open_engine_pipes
        if start_engine; then
            name=Stockfish
            [[ -s $RUN/name ]] && name=$(< "$RUN/name")
            send_json 200 "{\"ok\":true,\"name\":$(json_string "$name"),\"threads\":$THREADS,\"hashMb\":$HASH_MB,\"eloMin\":1320,\"eloMax\":3190}"
        else
            send_json 200 "{\"ok\":false,\"error\":$(json_string "Could not start Stockfish: $ERR")}"
        fi
    elif [[ $method == POST && $path == /api/go ]]; then
        if [[ -z $EXE ]]; then
            send_json 503 '{"error":"Stockfish executable not found"}'
            return
        fi
        if ((length > 0 && length <= 1048576)); then
            LC_ALL=C read -r -t 10 -N "$length" body
        fi
        if ! parsed=$(parse_body <<< "$body") || [[ -z $parsed ]]; then
            send_json 400 '{"error":"Bad request"}'
            return
        fi
        read -r depth movetime elo multipv moves <<< "$parsed"
        open_engine_pipes
        if run_search "$depth" "$movetime" "$elo" "$multipv" "$moves"; then
            send_json 200 "$RESULT"
        else
            stop_engine
            send_json 500 "{\"error\":$(json_string "$ERR")}"
        fi
    elif [[ $method == GET && $path == /textures/* ]]; then
        full=${path#/}
        full=${full//%/\\x}
        printf -v full '%b' "$full"
        full=$(realpath -m -- "$ROOT/$full")
        case ${full,,} in
            *.svg) mime=image/svg+xml ;;
            *.png) mime=image/png ;;
            *.webp) mime=image/webp ;;
            *.jpg | *.jpeg) mime=image/jpeg ;;
            *) mime="" ;;
        esac
        if [[ -n $mime && $full == "$ROOT/textures/"* && -f $full ]]; then
            send_file "$full" "$mime" no-cache
        else
            send_text 404 "Not found"
        fi
    else
        send_text 404 "Not found"
    fi
}

cleanup() {
    [[ -n $SERVER_PID ]] && kill "$SERVER_PID" 2>/dev/null
    stop_engine
    rm -rf "$RUN"
}

main() {
    local tool cores url
    for tool in socat jq flock realpath; do
        command -v "$tool" > /dev/null || { echo "Missing required tool: $tool"; exit 1; }
    done

    export ROOT SF_SELF RUN EXE PORT THREADS HASH_MB
    SF_SELF=$(realpath "${BASH_SOURCE[0]}")
    ROOT=$(dirname "$SF_SELF")
    PORT=${PORT:-8787}
    cores=$(($(nproc) - 1))
    ((cores > 8)) && cores=8
    ((cores < 1)) && cores=1
    THREADS=${THREADS:-$cores}
    HASH_MB=${HASH_MB:-256}
    EXE=$(find_engine)
    [[ -n $EXE && ! -x $EXE ]] && chmod +x "$EXE"

    RUN=$(mktemp -d)
    mkfifo "$RUN/in" "$RUN/out"
    exec 7<> "$RUN/in" 8<> "$RUN/out"
    trap cleanup EXIT
    trap 'exit 0' INT TERM HUP

    socat "TCP-LISTEN:$PORT,bind=127.0.0.1,reuseaddr,fork" SYSTEM:'exec bash \"$SF_SELF\" --handle' &
    SERVER_PID=$!
    sleep 0.5
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        echo "Could not start the server on port $PORT."
        echo "Is another copy already running? Close it and try again."
        exit 1
    fi

    url="http://localhost:$PORT"
    echo "StockFIH bridge running at $url"
    if [[ -n $EXE ]]; then
        echo "Stockfish: $EXE"
    else
        echo "NOTE: Stockfish .exe not found (looked next to this script and in ./stockfish). The built-in engine still works."
    fi
    echo "Threads: $THREADS, Hash: $HASH_MB MB"
    echo "Press Ctrl+C to stop."

    if command -v xdg-open > /dev/null; then
        xdg-open "$url/" > /dev/null 2>&1 &
    fi

    wait "$SERVER_PID"
}

shopt -s nullglob
if [[ $1 == --handle ]]; then
    handle_request
else
    main
fi
