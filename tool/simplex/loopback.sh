#!/usr/bin/env bash
set -euo pipefail
root=$1
export SMP_SERVER_CFG_PATH="$root/smp-cfg" SMP_SERVER_LOG_PATH="$root/smp-log"
export XFTP_SERVER_CFG_PATH="$root/xftp-cfg" XFTP_SERVER_LOG_PATH="$root/xftp-log"
mkdir -p "$root/files"
test "$(ls /sys/class/net | wc -l)" = 1 || test -z "$(ip route)"
test -z "$(ip route)"
"$root/smp" init --yes --ip 127.0.0.1 --no-password --store-log --source-code >"$root/smp-init"
"$root/xftp" init --ip 127.0.0.1 --quota 1gb --store-log --path "$root/files" >"$root/xftp-init"
for item in smp xftp; do
  port=5223
  file=smp-server
  scheme=smp
  if [[ "$item" = xftp ]]; then port=5233; file=file-server; scheme=xftp; fi
  cfg="$root/$item-cfg"
  sed -i -E "s/^port = .*/port = $port/;s/^(https|cert|key) = /#&/" "$cfg/$file.ini"
  echo "$scheme://$(cat "$cfg/fingerprint")@127.0.0.1:$port" >"$root/$item.addr"
  "$root/$item" start +RTS -N2 -RTS >"$root/$item.log" 2>&1 &
  pid=$!
  for _ in {1..60}; do
    if ss -ltn | grep -q ":$port "; then break; fi
    if ! kill -0 "$pid"; then tail -10 "$root/$item.log" | sed -E 's#(smp|xftp)://[^ ]+#local#g'; exit 1; fi
    sleep .25
  done
  ss -ltn | grep -q ":$port "
done
export TEST_SIMPLEX_LIB="$(find "$root" -name libsimplex.so -print -quit)"
test -f "$TEST_SIMPLEX_LIB"
export LD_LIBRARY_PATH="$(dirname "$TEST_SIMPLEX_LIB"):${LD_LIBRARY_PATH:-}"
export TEST_SMP_FILE="$root/smp.addr"
run_case() {
  flutter test --no-pub -j 1 --reporter expanded test/simplex_test.dart --plain-name 'Messenger through native SimpleX'
}
if [[ -n "${MESSENGER_LAB_PACKET_PROXY:-}" ]]; then
  test -x "$MESSENGER_LAB_PACKET_PROXY"
  "$MESSENGER_LAB_PACKET_PROXY" --isolated-fixture &
else
  python3 tool/simplex/loopback_socks.py &
fi
proxy=$!
trap 'kill "$proxy" 2>/dev/null || true; wait "$proxy" 2>/dev/null || true' EXIT
for _ in {1..50}; do
  if ss -ltn | grep -q ":9150 "; then break; fi
  sleep .1
done
kill -0 "$proxy"
ss -ltn | grep -q ":9150 "
echo 'Offline text'
run_case
echo 'XFTP attachment'
TEST_XFTP_FILE="$root/xftp.addr" run_case
echo 'Handover'
TEST_HANDOVER=1 run_case
echo 'Inbox recovery'
flutter test --no-pub -j 1 --reporter expanded tool/simplex/inbox_wakeup_test.dart
echo 'Receipt recovery after restart'
flutter test --no-pub -j 1 --reporter expanded tool/simplex/receipt_restart_test.dart
echo 'Native SMP call signaling, synthetic audio and video'
TEST_CALL_SMP=1 flutter test --no-pub -j 1 --reporter expanded test/internet_calls_test.dart --plain-name 'recent calls with native SMP'

# The alternative fixture must report actual bidirectional virtual TCP bytes
# for both protocols. Keep the existing default loopback path unchanged.
if [[ -n "${MESSENGER_LAB_PACKET_PROXY:-}" ]]; then
  kill -TERM "$proxy"
  wait "$proxy"
  trap - EXIT

  # Separately verify exact SDK fixed authentication and required public
  # host/private SMP routing on the isolated userspace packet fixture.
  # These credentials are disposable and never leave this test namespace.
  export MESSENGER_LAB_AUTH_USER="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
  export MESSENGER_LAB_AUTH_PASS="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
  "$MESSENGER_LAB_PACKET_PROXY" --isolated-fixture &
  proxy=$!
  trap 'kill "$proxy" 2>/dev/null || true; wait "$proxy" 2>/dev/null || true' EXIT
  for _ in {1..50}; do
    if ss -ltn | grep -q ":9150 "; then break; fi
    sleep .1
  done
  kill -0 "$proxy"
  ss -ltn | grep -q ":9150 "
  echo 'Authenticated SDK text'
  run_case
  echo 'Authenticated SDK XFTP'
  TEST_XFTP_FILE="$root/xftp.addr" run_case
  echo 'Veilid SDK proxy contract (isolated fixture; not a public Veilid route) text'
  MESSENGER_LAB_PROXY_CONTRACT=veilid run_case
  echo 'Veilid SDK proxy contract (isolated fixture; not a public Veilid route) XFTP'
  MESSENGER_LAB_PROXY_CONTRACT=veilid TEST_XFTP_FILE="$root/xftp.addr" run_case
  kill -TERM "$proxy"
  wait "$proxy"
  trap - EXIT
fi
