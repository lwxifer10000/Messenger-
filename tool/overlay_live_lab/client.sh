#!/usr/bin/env bash
# Runs inside the client namespace: no route to underlay or server TCP sockets.
set -euo pipefail
root=$1
sdk=$2
repo=$3
mode=$4
export MESSENGER_LAB_AUTH_USER=$5 MESSENGER_LAB_AUTH_PASS=$6
if [[ "$mode" == veilid ]]; then export MESSENGER_LAB_PROXY_CONTRACT=veilid; fi
export TEST_SIMPLEX_LIB="$(find "$sdk" -name libsimplex.so -print -quit)"
test -f "$TEST_SIMPLEX_LIB"
export LD_LIBRARY_PATH="$(dirname "$TEST_SIMPLEX_LIB"):${LD_LIBRARY_PATH:-}"
export TEST_SMP_FILE="$root/smp.addr"
export LIVE_OVERLAY_LAB=1
test -z "$(ip route)"
test -z "$(ip -6 route show default)"
test "$(ip -o link show | wc -l)" = 1
python3 "$repo/tool/overlay_live_lab/bridge.py" tcp-to-unix --socket "$root/client.sock" --port 9150 &
p=$!
trap 'kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true' EXIT
for _ in {1..50}; do
    if ss -ltn | grep -q ':9150 '; then break; fi
    sleep .1
done
ss -ltn | grep -q ':9150 '
python3 - <<'PY'
import os, socket, struct

for port in (5223,5233):
    with socket.socket() as s:
        s.settimeout(1)
        assert s.connect_ex(("127.0.0.1",port)) != 0, "server bypass found"
with socket.socket() as s:
    s.settimeout(1)
    assert s.connect_ex(("192.0.2.1",443)) != 0, "underlay route found"

def read(s,n):
    b=b""
    while len(b)<n:
        p=s.recv(n-len(b))
        if not p: break
        b+=p
    return b
def auth(s,user,password):
    s.sendall(b"\x05\x01\x02")
    assert read(s,2)==b"\x05\x02"
    s.sendall(b"\x01"+bytes([len(user)])+user+bytes([len(password)])+password)
    return read(s,2)
u=os.environ["MESSENGER_LAB_AUTH_USER"].encode()
p=os.environ["MESSENGER_LAB_AUTH_PASS"].encode()
with socket.create_connection(("127.0.0.1",9150),3) as s:
    assert auth(s,u,b"wrong")==b"\x01\x01"
with socket.create_connection(("127.0.0.1",9150),3) as s:
    assert auth(s,u,p)==b"\x01\x00"
    s.sendall(b"\x05\x01\x00\x01"+socket.inet_aton("192.0.2.1")+struct.pack("!H",443))
    result=read(s,2)
    assert result!=b"\x05\x00", "arbitrary host accepted"
print("PASS: no direct route, no direct servers, wrong credentials and public destination rejected")
PY
cd "$repo"
echo "Real native SDK: messages, offline delivery, receipts"
flutter test --no-pub -j 1 --reporter expanded test/simplex_test.dart --plain-name 'Messenger through native SimpleX'
echo "Real native SDK: XFTP upload/download byte verification"
TEST_XFTP_FILE="$root/xftp.addr" flutter test --no-pub -j 1 --reporter expanded test/simplex_test.dart --plain-name 'Messenger through native SimpleX'
