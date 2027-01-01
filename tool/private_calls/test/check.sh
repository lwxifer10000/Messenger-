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
