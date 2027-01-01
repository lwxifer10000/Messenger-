#!/usr/bin/env bash
set -euo pipefail
export BENCH_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
d=$(mktemp -d)
pids=()
cleanup(){ for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; wait || true; rm -rf "$d"; }
trap cleanup EXIT
mkdir -m 700 "$d/client" "$d/server"
tor --version | head -1
python3 bench.py server 127.0.0.1 >"$d/echo.log" 2>&1 & pids+=("$!")
tor --DataDirectory "$d/server" --SocksPort 0 --ClientOnly 1 --HiddenServiceDir "$d/hs" --HiddenServicePort "19377 127.0.0.1:19377" --Log "notice stdout" >"$d/server.log" 2>&1 & pids+=("$!")
tor --DataDirectory "$d/client" --SocksPort 127.0.0.1:19050 --ClientOnly 1 --Log "notice stdout" >"$d/client.log" 2>&1 & pids+=("$!")
start=$SECONDS
while (( SECONDS - start < 150 )); do
    if grep -q 'Bootstrapped 100%' "$d/client.log" && grep -q 'Bootstrapped 100%' "$d/server.log" && test -s "$d/hs/hostname"; then
        echo "Both Tor clients bootstrapped; attempting ephemeral onion service"
        timeout 300 python3 bench.py tor "$(cat "$d/hs/hostname")"
        exit $?
    fi
    sleep 3
done
# Only bootstrap phase, no private keys or endpoint names in output.
echo "Tor bootstrap deadline; client/server latest bootstrap markers:"
grep -oE 'Bootstrapped [0-9]+%' "$d/client.log" | tail -1 || true
grep -oE 'Bootstrapped [0-9]+%' "$d/server.log" | tail -1 || true
exit 1
