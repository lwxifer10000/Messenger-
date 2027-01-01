#!/usr/bin/env bash
# Disposable CI runner only; each actual app-scoped embedded API context runs
# in a distinct routed namespace. There is no TUN/VPN within either namespace.
set -euo pipefail
binary=$(realpath "$1")
lib=$(realpath "$2")
root=$(mktemp -d)
runner=$(id -un)
wan=$(ip -4 route show default | awk 'NR==1{print $5}')
old=$(sysctl -n net.ipv4.ip_forward)
pids=()
cleanup(){
    for ns in mlcapi1 mlcapi2; do
        sudo ip netns pids "$ns" 2>/dev/null | xargs -r sudo kill 2>/dev/null || true
        sudo ip netns del "$ns" 2>/dev/null || true
    done
    sudo iptables -D FORWARD -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP 2>/dev/null || true
    sudo iptables -D FORWARD -s 10.186.0.0/16 -o "$wan" -j ACCEPT 2>/dev/null || true
    sudo iptables -D FORWARD -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
    sudo iptables -t nat -D POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE 2>/dev/null || true
    sudo sysctl -qw net.ipv4.ip_forward="$old" || true
    sudo rm -rf "$root"
}
trap cleanup EXIT
python3 -c 'import secrets; print(secrets.token_hex(32))' >"$root/token"
if curl --fail --location --retry 1 --max-time 25 'https://seed.lokinet.org' -o "$root/mainnet.signed" && test -s "$root/mainnet.signed" && [[ "$(head -c 1 "$root/mainnet.signed")" == l || "$(head -c 1 "$root/mainnet.signed")" == d ]] && [[ "$(stat -c %s "$root/mainnet.signed")" -lt 1048576 ]]; then
    echo "Downloaded official signed bootstrap, native API must verify signature."
else
    rm -f "$root/mainnet.signed"
fi
sudo sysctl -qw net.ipv4.ip_forward=1
sudo iptables -I FORWARD 1 -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP
sudo iptables -I FORWARD 2 -s 10.186.0.0/16 -o "$wan" -j ACCEPT
sudo iptables -I FORWARD 3 -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
sudo iptables -t nat -A POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE
for i in 1 2; do
    ns=mlcapi$i
    sudo ip netns add "$ns"
    sudo ip link add "mlchost$i" type veth peer name "mlcpeer$i"
    sudo ip link set "mlcpeer$i" netns "$ns"
    sudo ip addr add "10.186.$i.1/24" dev "mlchost$i"
    sudo ip link set "mlchost$i" up
    sudo ip -n "$ns" addr add "10.186.$i.2/24" dev "mlcpeer$i"
    sudo ip -n "$ns" link set "mlcpeer$i" up
    sudo ip -n "$ns" link set lo up
    sudo ip -n "$ns" route add default via "10.186.$i.1"
    mkdir -m 700 "$root/home$i"
    side=receiver; [[ "$i" == 1 ]] && side=sender
    sudo ip netns exec "$ns" runuser -u "$runner" -- env HOME="$root/home$i" XDG_CONFIG_HOME="$root/home$i" XDG_DATA_HOME="$root/home$i" LD_LIBRARY_PATH="$lib" DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent         timeout 420 "$binary" "$side" "$root" >"$root/$side.log" 2>&1 & pids+=("$!")
done
# Ensure the app-scoped API has not created a TUN or installed VPN routes.
for n in $(seq 1 100); do
    if (( n % 5 == 0 )); then tail -n 4 "$root/sender.log" "$root/receiver.log" || true; fi
    if [[ -f "$root/sender.armed" && -f "$root/receiver.armed" ]]; then break; fi
    if ! kill -0 "${pids[0]}" 2>/dev/null || ! kill -0 "${pids[1]}" 2>/dev/null; then break; fi
    sleep 3
done
for i in 1 2; do
    # Expected only one veth (underlay) and loopback.
    test "$(sudo ip -n "mlcapi$i" -o link show | wc -l)" = 2
    sudo ip -n "mlcapi$i" route show default | grep -q "via 10.186.$i.1"
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
tail -n 40 "$root/sender.log" "$root/receiver.log"
test "$rc" = 0
grep -q 'PASS real native C API private UDP peer sender .*packets=12 close=success' "$root/sender.log"
grep -q 'PASS real native C API private UDP peer receiver .*packets=12 close=success' "$root/receiver.log"
