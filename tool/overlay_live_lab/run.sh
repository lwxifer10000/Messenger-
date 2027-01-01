#!/usr/bin/env bash
# Disposable GitHub-hosted CI runner only. Never run on an end-user device.
set -euo pipefail
mode=$1
[[ "$mode" == veilid || "$mode" == lokinet || "$mode" == mixed ]]
sdk=$(realpath "$2")
repo=$(pwd)
root=$(mktemp -d /tmp/ml241.XXXXXX)
runner=$(id -un)
pids=()
names=(mlsdk mlservers)
forwarded=0
old_forward=$(sysctl -n net.ipv4.ip_forward)
wan=$(ip -4 route show default | awk 'NR==1{print $5}')
cleanup(){
    for n in "${names[@]}"; do
        sudo ip netns pids "$n" 2>/dev/null | xargs -r sudo kill 2>/dev/null || true
        sudo ip netns del "$n" 2>/dev/null || true
    done
    for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
    if [[ "$forwarded" == 1 ]]; then
        sudo iptables -D FORWARD -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP 2>/dev/null || true
        sudo iptables -D FORWARD -s 10.186.0.0/16 -o "$wan" -j ACCEPT 2>/dev/null || true
        sudo iptables -D FORWARD -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
        sudo iptables -t nat -D POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE 2>/dev/null || true
        sudo sysctl -qw net.ipv4.ip_forward="$old_forward" || true
    fi
    sudo rm -rf "$root"
}
trap cleanup EXIT
export MESSENGER_LAB_AUTH_USER="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
export MESSENGER_LAB_AUTH_PASS="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
export OVERLAY_LAB_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
export OVERLAY_LAB_ROOT="$root"
for n in "${names[@]}"; do
    sudo ip netns add "$n"
    sudo ip -n "$n" link set lo up
done
# Separate server namespace, with no veth, no default route and no public socket.
if [[ "${OPERATOR_PROBE:-}" == 1 ]]; then
    [[ "$mode" != mixed ]]
    mkdir -m 700 "$root/tor"
    tor --DataDirectory "$root/tor" --SocksPort "unix:$root/tor.sock OnionTrafficOnly" \
        --ClientOnly 1 --AvoidDiskWrites 1 --Log "notice stdout" >"$root/tor.log" 2>&1 & pids+=("$!")
    for _ in {1..120}; do
        if grep -q 'Bootstrapped 100%' "$root/tor.log"; then break; fi
        if ! kill -0 "${pids[-1]}" 2>/dev/null; then tail -10 "$root/tor.log"; exit 1; fi
        sleep 2
    done
    grep -q 'Bootstrapped 100%' "$root/tor.log" || { tail -5 "$root/tor.log"; exit 1; }
    sudo ip netns exec mlservers runuser -u "$runner" -- env OVERLAY_LAB_ROOT="$root" OVERLAY_LAB_TOKEN="$OVERLAY_LAB_TOKEN" \
        /usr/bin/python3 "$repo/tool/overlay_live_lab/operators.py" gateway >"$root/servers.log" 2>&1 & pids+=("$!")
else
sudo ip netns exec mlservers runuser -u "$runner" -- env PATH="$PATH" HOME="$HOME"     bash "$repo/tool/overlay_live_lab/servers.sh" "$root" "$repo/tool/overlay_live_lab/bridge.py" "$sdk"     >"$root/servers.log" 2>&1 & pids+=("$!")
fi
for _ in {1..100}; do
    [[ -e "$root/servers.ready" ]] && break
    sleep .3
done
if [[ ! -e "$root/servers.ready" ]]; then tail -30 "$root/servers.log"; exit 1; fi

if [[ "$mode" == veilid || "$mode" == mixed ]]; then
    # Public private AppCall endpoints, both outside SDK/server namespaces.
    mkdir -m 700 "$root/sender" "$root/receiver"
    OVERLAY_LAB_SOCKET=veilid.sock "$repo/tool/overlay_live_lab/veilid/target/debug/messenger-private-stream-lab" >"$root/veilid.log" 2>&1 & pids+=("$!")
    for _ in {1..100}; do
        if [[ -S "$root/veilid.sock" ]]; then break; fi
        if ! kill -0 "${pids[-1]}" 2>/dev/null; then tail -20 "$root/veilid.log"; exit 1; fi
        sleep 3
    done
    if [[ ! -S "$root/veilid.sock" ]]; then tail -20 "$root/veilid.log"; exit 1; fi
    grep -q 'verified private stream bridge ready' "$root/veilid.log"
fi
if [[ "$mode" == lokinet || "$mode" == mixed ]]; then
    # Pinned authenticated Lokinet release as in the earlier public peer test.
    curl --fail --location --retry 2 --max-time 120 'https://github.com/oxen-io/lokinet/releases/download/v0.9.14/lokinet-linux-amd64-v0.9.14.tar.xz' -o "$root/lokinet.tar.xz"
    echo "4097f96779a007abf35f37a46394eb5af39debd27244c190ce6867caf7a5115d  $root/lokinet.tar.xz" | sha256sum -c -
    tar -xJf "$root/lokinet.tar.xz" -C "$root"
    bin=$(find "$root" -type f -name lokinet -print -quit)
    test -n "$bin"; chmod +x "$bin"
    # Same bounded official bootstrap refresh and signature verification;
    # invalid downloads never replace the pinned signed built-in bootstrap.
    bootstrap_config=""
    if curl --fail --location --retry 1 --max-time 25 'https://seed.lokinet.org' -o "$root/mainnet.signed" && test -s "$root/mainnet.signed" && [[ "$(head -c 1 "$root/mainnet.signed")" == l || "$(head -c 1 "$root/mainnet.signed")" == d ]] && [[ "$(stat -c %s "$root/mainnet.signed")" -lt 1048576 ]]; then
        bootstrap_config=$(printf '[bootstrap]\nadd-node=%s' "$root/mainnet.signed")
    fi
    test -c /dev/net/tun || sudo modprobe tun
    sudo sysctl -qw net.ipv4.ip_forward=1
    forwarded=1
    sudo iptables -I FORWARD 1 -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP
    sudo iptables -I FORWARD 2 -s 10.186.0.0/16 -o "$wan" -j ACCEPT
    sudo iptables -I FORWARD 3 -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    sudo iptables -t nat -A POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE
    for i in 1 2; do
        n=mlnode$i
        names+=("$n")
        sudo ip netns add "$n"
        sudo ip link add "mlhost$i" type veth peer name "mlpeer$i"
        sudo ip link set "mlpeer$i" netns "$n"
        sudo ip addr add "10.186.$i.1/24" dev "mlhost$i"
        sudo ip link set "mlhost$i" up
        sudo ip -n "$n" addr add "10.186.$i.2/24" dev "mlpeer$i"
        sudo ip -n "$n" link set "mlpeer$i" up
        sudo ip -n "$n" link set lo up
        sudo ip -n "$n" route add default via "10.186.$i.1"
        mkdir -m 700 "$root/$i"
        cat > "$root/$i/lokinet.ini" <<CONFIG
[router]
data-dir=$root/$i
[network]
reachable=true
ifname=lokibench
ifaddr=10.77.0.1/16
[dns]
upstream=
bind=127.0.0.1:53
[api]
enabled=false
[logging]
type=print
level=info
$bootstrap_config
CONFIG
        sudo ip netns exec "$n" env DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent "$bin" --config "$root/$i/lokinet.ini" >"$root/$i.log" 2>&1 & pids+=("$!")
    done
    name=""
    for _ in $(seq 1 40); do
        name=$(sudo ip netns exec mlnode2 dig +time=2 +tries=1 +short @127.0.0.1 localhost.loki CNAME 2>/dev/null | grep -E '^[a-z0-9]{52}\.loki\.$' | head -1 || true)
        if [[ -n "$name" ]] && sudo ip -n mlnode1 addr show dev lokibench >/dev/null 2>&1 && sudo ip -n mlnode2 addr show dev lokibench >/dev/null 2>&1; then break; fi
        sleep 3
    done
    if [[ -z "$name" ]]; then echo "Lokinet endpoint unavailable"; tail -n 40 "$root/1.log" "$root/2.log"; exit 1; fi
    dst=""
    # Public introduction sets may be published after the local interface is up.
    # This is a bounded laboratory wait, not an app startup delay.
    for _ in $(seq 1 65); do
        dst=$(sudo ip netns exec mlnode1 dig +time=4 +tries=1 +short @127.0.0.1 "$name" A 2>/dev/null | grep -E '^10\.77\.[0-9]+\.[0-9]+$' | grep -vx '10.77.0.1' | head -1 || true)
        [[ -n "$dst" ]] && break
        sleep 3
    done
    if [[ -z "$dst" ]]; then echo "No mapped .loki address"; tail -n 40 "$root/1.log" "$root/2.log"; exit 1; fi
    sudo ip -n mlnode1 route get "$dst" | grep -q 'dev lokibench'
    # No public exit: only server namespace's two fixed Unix service sockets.
    for item in smp xftp; do
        port=5223; [[ "$item" == xftp ]] && port=5233
        sudo ip netns exec mlnode2 runuser -u "$runner" -- python3 "$repo/tool/overlay_live_lab/bridge.py" tcp-to-unix             --socket "$root/$item.sock" --bind 10.77.0.1 --port "$port" >"$root/relay-$item.log" 2>&1 & pids+=("$!")
    done
    sudo ip netns exec mlnode1 runuser -u "$runner" -- env MESSENGER_LAB_AUTH_USER="$MESSENGER_LAB_AUTH_USER" MESSENGER_LAB_AUTH_PASS="$MESSENGER_LAB_AUTH_PASS"         python3 "$repo/tool/overlay_live_lab/bridge.py" lokinet-socks --socket "$root/lokinet.sock" --destination "$dst"         >"$root/lokinet.log" 2>&1 & pids+=("$!")
    for _ in {1..60}; do [[ -S "$root/lokinet.sock" ]] && break; sleep .2; done
    test -S "$root/lokinet.sock"
    echo "Remote .loki mapped and SOCKS sockets bound to its private overlay interface; inter-namespace underlay packets forbidden."
fi

if [[ "${OPERATOR_PROBE:-}" == 1 ]]; then
    test -z "$(sudo ip -n mlsdk route)"
    test -z "$(sudo ip -n mlsdk -6 route show default)"
    test "$(sudo ip -n mlsdk -o link show | wc -l)" = 1
    test -z "$(sudo ip -n mlservers route)"
    result=0
    count=$(/usr/bin/python3 "$repo/tool/overlay_live_lab/operators.py" count)
    for ((index=0; index<count; index++)); do
        echo "Checking preset $((index+1)) of $count"
        sudo ip netns exec mlsdk runuser -u "$runner" -- env \
            OVERLAY_LAB_ROOT="$root" OVERLAY_LAB_TOKEN="$OVERLAY_LAB_TOKEN" \
            MESSENGER_LAB_AUTH_USER="$MESSENGER_LAB_AUTH_USER" MESSENGER_LAB_AUTH_PASS="$MESSENGER_LAB_AUTH_PASS" \
            timeout 105 /usr/bin/python3 "$repo/tool/overlay_live_lab/operators.py" "$mode" "$index" || result=1
    done
    sleep 4
    tail -10 "$root/servers.log"
    grep private_bytes "$root/$mode.log" | tail -1
    exit "$result"
fi

# No external interfaces and no direct TCP access to server. Flutter uses
# the exact pinned native SimpleX SDK through the authenticated proxy.
set +e
sudo ip netns exec mlsdk runuser -u "$runner" -- env PATH="$PATH" HOME="$HOME" FLUTTER_ROOT="$FLUTTER_ROOT" CI=true     bash "$repo/tool/overlay_live_lab/client.sh" "$root" "$sdk" "$repo" "$mode" "$MESSENGER_LAB_AUTH_USER" "$MESSENGER_LAB_AUTH_PASS"
result=$?
set -e
sleep 4
logs=()
if [[ "$mode" == veilid || "$mode" == mixed ]]; then logs+=("$root/veilid.log"); fi
if [[ "$mode" == lokinet || "$mode" == mixed ]]; then logs+=("$root/lokinet.log"); fi
for log in "${logs[@]}"; do grep 'private_bytes' "$log" | tail -6 || true; done
if [[ "$result" != 0 ]]; then
    echo "Native SDK over $mode failed or timed out; do not activate this route."
    tail -n 10 "${logs[@]}"
    exit "$result"
fi
# Mixed test sends one file in each direction so each path must prove both
# protocols and both byte directions, independently (no aggregate credit).
python3 - "${logs[@]}" <<'COUNTERS'
import re,sys
from pathlib import Path
for log in sys.argv[1:]:
    s=Path(log).read_text()
    m=re.findall(r"private_bytes smp_up=(\d+) smp_down=(\d+) xftp_up=(\d+) xftp_down=(\d+)",s)
    assert m, f"no private overlay counters: {Path(log).name}"
    a,b,c,d=map(int,m[-1])
    assert min(a,b)>4096 and min(c,d)>500_000,(a,b,c,d)
    print(f"PASS: {Path(log).stem} private SMP bidirectional bytes {a}/{b}; XFTP bytes {c}/{d}")
COUNTERS
