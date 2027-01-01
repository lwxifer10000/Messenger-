#!/usr/bin/env bash
set -euo pipefail
export BENCH_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
export BENCH_DIR="$(mktemp -d)"
p=""
cleanup(){ if [[ -n "$p" ]]; then kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; fi; rm -rf "$BENCH_DIR"; }
trap cleanup EXIT
mkdir "$BENCH_DIR/sender" "$BENCH_DIR/receiver"
cargo build --manifest-path veilid/Cargo.toml
veilid/target/debug/messenger-overlay-bench >"$BENCH_DIR/node.log" 2>&1 & p=$!
for i in $(seq 1 75); do
    if grep -q 'private bridge ready' "$BENCH_DIR/node.log"; then
        echo "Verified Veilid route allocated; synthetic echo over private AppCall only"
        timeout 300 python3 bench.py veilid 127.0.0.1
        exit $?
    fi
    kill -0 "$p" 2>/dev/null || { tail -12 "$BENCH_DIR/node.log"; exit 1; }
    sleep 3
done
echo "Veilid did not allocate a private route within timeout"; tail -12 "$BENCH_DIR/node.log"; exit 1
