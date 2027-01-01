#!/usr/bin/env bash
set -euo pipefail
export BENCH_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
d=$(mktemp -d)
old_forward=$(sysctl -n net.ipv4.ip_forward)
wan=$(ip -4 route show default | awk 'NR==1{print $5}')
pids=()
cleanup(){
  for n in mbb1 mbb2; do
    sudo ip netns pids "$n" 2>/dev/null | xargs -r sudo kill 2>/dev/null || true
    sudo ip netns del "$n" 2>/dev/null || true
  done
  for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
  sudo iptables -D FORWARD -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP 2>/dev/null || true
  sudo iptables -D FORWARD -s 10.186.0.0/16 -o "$wan" -j ACCEPT 2>/dev/null || true
  sudo iptables -D FORWARD -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
  sudo iptables -t nat -D POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE 2>/dev/null || true
  sudo sysctl -qw net.ipv4.ip_forward="$old_forward" || true
  sudo rm -rf "$d"
}
trap cleanup EXIT
curl --fail --location --retry 2 --max-time 120 'https://github.com/oxen-io/lokinet/releases/download/v0.9.14/lokinet-linux-amd64-v0.9.14.tar.xz' -o "$d/lokinet.tar.xz"
echo "4097f96779a007abf35f37a46394eb5af39debd27244c190ce6867caf7a5115d  $d/lokinet.tar.xz" | sha256sum -c -
tar -xJf "$d/lokinet.tar.xz" -C "$d"
bin=$(find "$d" -type f -name lokinet -print -quit)
test -n "$bin"
chmod +x "$bin"
"$bin" --version | head -3 || true
# Official upstream refresh, used only in this isolated test, never in the app.
# Lokinet validates signed RouterContacts when importing the bootstrap list.
if curl --fail --location --retry 1 --max-time 25 'https://seed.lokinet.org' -o "$d/mainnet.signed" && test -s "$d/mainnet.signed" && [[ "$(head -c 1 "$d/mainnet.signed")" == l || "$(head -c 1 "$d/mainnet.signed")" == d ]] && [[ "$(stat -c %s "$d/mainnet.signed")" -lt 1048576 ]]; then
  echo "Fetched official signed bootstrap; SHA256 (diagnostic): $(sha256sum "$d/mainnet.signed" | cut -d' ' -f1)"
  bootstrap_config=$(printf '[bootstrap]\nadd-node=%s' "$d/mainnet.signed")
else
  echo "Official bootstrap unavailable or not a bencoded RouterContact/list; use pinned built-in bootstrap (never bypass decoding/signatures)"
  bootstrap_config=""
fi
test -c /dev/net/tun || sudo modprobe tun
test -c /dev/net/tun
# Disposable CI runner only; not application or user's machine.
sudo sysctl -qw net.ipv4.ip_forward=1
sudo iptables -I FORWARD 1 -s 10.186.0.0/16 -d 10.186.0.0/16 -j DROP
sudo iptables -I FORWARD 2 -s 10.186.0.0/16 -o "$wan" -j ACCEPT
sudo iptables -I FORWARD 2 -i "$wan" -d 10.186.0.0/16 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
sudo iptables -t nat -A POSTROUTING -s 10.186.0.0/16 -o "$wan" -j MASQUERADE
for i in 1 2; do
  n=mbb$i
  sudo ip netns add "$n"
  sudo ip link add "mbhost$i" type veth peer name "mbpeer$i"
  sudo ip link set "mbpeer$i" netns "$n"
  sudo ip addr add "10.186.$i.1/24" dev "mbhost$i"
  sudo ip link set "mbhost$i" up
  sudo ip -n "$n" addr add "10.186.$i.2/24" dev "mbpeer$i"
  sudo ip -n "$n" link set "mbpeer$i" up
  sudo ip -n "$n" link set lo up
  sudo ip -n "$n" route add default via "10.186.$i.1"
  # Both endpoints have independent local overlay address spaces, never connect
  # using the underlay 10.186.* addresses. No exit DNS or global VPN defaults.
  mkdir -m 700 "$d/$i"
  cat >"$d/$i/lokinet.ini" <<EOF
[router]
data-dir=$d/$i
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
EOF
  sudo ip netns exec "$n" env DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent "$bin" --config "$d/$i/lokinet.ini" >"$d/$i.log" 2>&1 & pids+=("$!")
done
name=""
for i in $(seq 1 35); do
  name=$(sudo ip netns exec mbb2 dig +time=2 +tries=1 +short @127.0.0.1 localhost.loki CNAME 2>/dev/null | grep -E '^[a-z2-7]{52}\.loki\.$|^[a-z0-9]{52}\.loki\.$' | head -1 || true)
  if [[ -n "$name" ]] && sudo ip -n mbb1 addr show dev lokibench >/dev/null 2>&1 && sudo ip -n mbb2 addr show dev lokibench >/dev/null 2>&1; then break; fi
  sleep 3
done
if [[ -z "$name" ]]; then echo "Lokinet did not create an overlay endpoint"; tail -n 25 "$d/1.log" "$d/2.log"; exit 1; fi
echo "Two local overlay interfaces available; requesting remote .loki address through Lokinet DNS"
sudo ip netns exec mbb2 env BENCH_TOKEN="$BENCH_TOKEN" python3 "$PWD/bench.py" server 10.77.0.1 >"$d/echo.log" 2>&1 & pids+=("$!")
dst=""
for i in $(seq 1 30); do
  if [[ "$i" == 1 || "$i" == 10 || "$i" == 25 || "$i" == 30 ]]; then
    echo "Lokinet DNS probe attempt $i:"
    sudo ip netns exec mbb1 dig +time=4 +tries=1 +noall +comments +answer @127.0.0.1 "$name" A || true
    echo "Recent path/bootstrap messages:"
    grep -Ei 'bootstrap|path|connected|router|error|warn' "$d/1.log" "$d/2.log" | tail -n 6 || true
  fi
  dst=$(sudo ip netns exec mbb1 dig +time=4 +tries=1 +short @127.0.0.1 "$name" A 2>/dev/null | grep -E '^10\.77\.[0-9]+\.[0-9]+$' | grep -vx '10.77.0.1' | head -1 || true)
  [[ -n "$dst" ]] && break
  sleep 3
done
if [[ -z "$dst" ]]; then echo "No verified remote Lokinet address within timeout"; tail -n 25 "$d/1.log" "$d/2.log"; exit 1; fi
sudo ip -n mbb1 route get "$dst" | grep -q 'dev lokibench'
echo "Remote address maps to private overlay interface; no direct underlay route"
sudo ip netns exec mbb1 env BENCH_TOKEN="$BENCH_TOKEN" timeout 300 python3 "$PWD/bench.py" lokinet "$dst"
