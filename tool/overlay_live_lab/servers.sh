#!/usr/bin/env bash
# Runs only inside the server namespace with no external network routes.
set -euo pipefail
root=$1
bridge=$2
sdk=$3
test -z "$(ip route)"
test -z "$(ip -6 route show default)"
test "$(ls /sys/class/net | wc -l)" = 1 || test "$(ip -o link show | wc -l)" = 1
export SMP_SERVER_CFG_PATH="$root/smp-cfg" SMP_SERVER_LOG_PATH="$root/smp-log"
export XFTP_SERVER_CFG_PATH="$root/xftp-cfg" XFTP_SERVER_LOG_PATH="$root/xftp-log"
mkdir -p "$root/files"
"$sdk/smp" init --yes --ip 127.0.0.1 --no-password --store-log --source-code >"$root/smp-init"
"$sdk/xftp" init --ip 127.0.0.1 --quota 1gb --store-log --path "$root/files" >"$root/xftp-init"
pids=()
cleanup(){ for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; wait || true; }
trap cleanup EXIT
for item in smp xftp; do
  port=5223; file=smp-server
  if [[ "$item" = xftp ]]; then port=5233; file=file-server; fi
  cfg="$root/$item-cfg"
  sed -i -E "s/^port = .*/port = $port/;s/^(https|cert|key) = /#&/" "$cfg/$file.ini"
  echo "$item://$(cat "$cfg/fingerprint")@127.0.0.1:$port" >"$root/$item.addr"
  "$sdk/$item" start +RTS -N2 -RTS >"$root/$item.log" 2>&1 & pids+=("$!")
  for _ in {1..60}; do
    if ss -ltn | grep -q ":$port "; then break; fi
    sleep .25
  done
  ss -ltn | grep -q ":$port "
  python3 "$bridge" unix-to-local --socket "$root/$item.sock" --port "$port" & pids+=("$!")
done
for _ in {1..60}; do
  if [[ -S "$root/smp.sock" && -S "$root/xftp.sock" ]]; then break; fi
  sleep .1
done
test -S "$root/smp.sock"; test -S "$root/xftp.sock"
touch "$root/servers.ready"
wait
