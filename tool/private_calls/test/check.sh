#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/lokinet"
cp "$dir/fixture.hpp" "$tmp/lokinet/lokinet_udp.h"
touch "$tmp/lokinet/"{lokinet_addr,lokinet_context,lokinet_misc}.h
g++ -std=c++17 -Wall -Wextra -Werror -pthread -fsanitize=address,undefined -no-pie \
  -I"$tmp" -I"${1:?directory containing peer_gate.hpp}" "$dir/session.cpp" -o "$tmp/session"
"$tmp/session"

# Exercise the exact Rust mailbox without linking the Android runtime.
if command -v rustc >/dev/null; then
  {
    echo 'use std::collections::VecDeque;'
    sed -n '/^\/\/ Order only waiting packets/,/^struct Session {/ { /^struct Session {/!p; }' "$dir/../session.rs"
  } > "$tmp/outbox.rs"
  rustc --edition=2021 --test "$tmp/outbox.rs" -o "$tmp/outbox"
  "$tmp/outbox" --exact voice_before_waiting_video | tee "$tmp/result"
  grep -q '1 passed' "$tmp/result"
elif [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  exit 1
fi
