"""CI-only operator interoperability. No SDK accounts, queue or file operations."""
import asyncio
import base64
import hashlib
import hmac
import os
from pathlib import Path
import socket
import sys
import time
from bridge import close, pipes

# simplex-chat v7.1.7 Operators/Presets.hs and its pinned simplexmq
# 30d3edf0e272c2da0af64f83dce9b7d53a5f1eb2 FileTransfer/Client/Presets.hs.
PRESETS = [
    [
        "smp",
        "0YuTwO05YJWS8rkjn9eLJDjQhFKvIYd8d4xG8X1blIU=",
        "smp8.simplex.im",
        "beccx4yfxxbvyhqypaavemqurytl6hozr47wfc7uuecacjqdvwpw2xid.onion"
    ],
    [
        "smp",
        "xQW_ufMkGE20UrTlBl8QqceG1tbuylXhr9VOLPyRJmw=",
        "smp1.simplexonflux.com",
        "qb4yoanyl4p7o33yrknv4rs6qo7ugeb2tu2zo66sbebezs4cpyosarid.onion"
    ],
    [
        "xftp",
        "92Sctlc09vHl_nAqF2min88zKyjdYJ9mgxRCJns5K2U=",
        "xftp1.simplexonflux.com",
        "apl3pumq3emwqtrztykyyoomdx4dg6ysql5zek2bi3rgznz7ai3odkid.onion"
    ],
    [
        "xftp",
        "da1aH3nOT-9G8lV7bWamhxpDYdJ1xmW7j3JpGaDR5Ug=",
        "xftp1.simplex.im",
        "blisztokwh6alt5oem45f2eksm2xdowxszmhjesntcyolmhutoon7sid.onion"
    ]
]
ROOT = Path(os.environ["OVERLAY_LAB_ROOT"])
SECRET = bytes.fromhex(os.environ["OVERLAY_LAB_TOKEN"])
if len(SECRET) != 32:
    raise ValueError("invalid test secret")


def ticket(index):
    return hmac.digest(SECRET, b"public-fixture-v1" + bytes([index]), "sha256")


def destination(protocol, request):
    for i, (kind, _, _, onion) in enumerate(PRESETS):
        if kind == protocol and hmac.compare_digest(request, ticket(i)):
            return i, onion.encode(), 5223 if kind == "smp" else 443
    raise ValueError("unknown service")


async def connect_tor(reader, writer, address, port):
    writer.write(b"\x05\x01\x00")
    await writer.drain()
    if await reader.readexactly(2) != b"\x05\x00":
        raise OSError("Tor authentication")
    writer.write(b"\x05\x01\x00\x03" + bytes([len(address)]) + address + port.to_bytes(2, "big"))
    await writer.drain()
    reply = await reader.readexactly(4)
    if reply[:3] != b"\x05\x00\x00":
        raise OSError("Tor onion connection failed", reply[1])
    n = {1: 4, 4: 16}.get(reply[3])
    if reply[3] == 3:
        n = (await reader.readexactly(1))[0]
    if not n:
        raise OSError("Tor response format")
    await reader.readexactly(n + 2)


async def gateway():
    used = set()

    async def accept(protocol, reader, writer):
        other = None
        try:
            async with asyncio.timeout(100):
                token = await asyncio.wait_for(reader.readexactly(32), 8)
                index, onion, port = destination(protocol, token)
                if index in used:
                    raise ValueError("duplicate")
                used.add(index)
                remote, other = await asyncio.open_unix_connection(ROOT / "tor.sock")
                await connect_tor(remote, other, onion, port)
                writer.write(b"\x01")
                await writer.drain()
                await pipes((reader, writer), (remote, other))
        except (OSError, ValueError, asyncio.IncompleteReadError, TimeoutError) as err:
            print(protocol, "bridge closed", type(err).__name__, str(err)[:90], flush=True)
        finally:
            await close(writer)
            await close(other)

    servers = []
    for protocol in ("smp", "xftp"):
        path = ROOT / (protocol + ".sock")
        servers.append(await asyncio.start_unix_server(
            lambda r, w, p=protocol: accept(p, r, w), path))
        path.chmod(0o600)
    (ROOT / "servers.ready").touch()
    await asyncio.gather(*(s.serve_forever() for s in servers))


def read(s, n):
    out = bytearray()
    while len(out) < n:
        data = s.recv(n - len(out))
        if not data:
            raise ConnectionError("closed by bridge")
        out.extend(data)
    return bytes(out)


def check(s, expected):
    if read(s, len(expected)) != expected:
        raise ConnectionError("proxy refused")


def probe(mode, i):
    from OpenSSL import SSL, crypto
    kind, fingerprint, host, _ = PRESETS[i]
    pin = base64.urlsafe_b64decode(fingerprint)
    start = time.monotonic()
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(90)
        sock.connect(str(ROOT / (mode + ".sock")))
        sock.sendall(b"\x05\x01\x02")
        check(sock, b"\x05\x02")
        user = os.environ["MESSENGER_LAB_AUTH_USER"].encode()
        password = os.environ["MESSENGER_LAB_AUTH_PASS"].encode()
        sock.sendall(b"\x01" + bytes([len(user)]) + user + bytes([len(password)]) + password)
        check(sock, b"\x01\x00")
        port = 5223 if kind == "smp" else 5233
        sock.sendall(b"\x05\x01\x00\x01\x7f\x00\x00\x01" + port.to_bytes(2,"big"))
        check(sock, b"\x05\x00\x00\x01")
        read(sock, 6)
        sock.sendall(ticket(i))
        check(sock, b"\x01")
        # No application data. Independently validate the complete TLS chain
        # against the exact operator CA pin before reporting any success.
        ctx = SSL.Context(SSL.TLS_CLIENT_METHOD)
        ctx.set_min_proto_version(SSL.TLS1_2_VERSION)
        if kind == "xftp":
            ctx.set_alpn_protos([b"h2"])
        sock.setblocking(True)
        tls = SSL.Connection(ctx, sock)
        tls.set_connect_state()
        tls.do_handshake()
        chain = tls.get_peer_cert_chain()
        if not chain or len(chain) < 2:
            raise ValueError("operator CA missing")
        der = crypto.dump_certificate(crypto.FILETYPE_ASN1, chain[-1])
        if not hmac.compare_digest(hashlib.sha256(der).digest(), pin):
            raise ValueError("operator CA mismatch")
        trust = crypto.X509Store()
        trust.add_cert(chain[-1])
        crypto.X509StoreContext(trust, chain[0], chain[1:-1]).verify_certificate()
        if kind == "xftp" and tls.get_alpn_proto_negotiated() != b"h2":
            raise ValueError("XFTP HTTP/2 not negotiated")
        print("PASS", mode, host, tls.get_protocol_version_name(),
              "pinned CA and chain", round(time.monotonic()-start, 2), flush=True)


def test_policy():
    if len(PRESETS) != 4 or len(set(ticket(i) for i in range(4))) != 4:
        raise ValueError("preset count")
    for i, (protocol, pin, _, onion) in enumerate(PRESETS):
        if len(onion) != 62 or not onion.endswith(".onion") or len(base64.urlsafe_b64decode(pin)) != 32:
            raise ValueError("invalid preset")
        if destination(protocol, ticket(i))[0] != i:
            raise ValueError("mapping")
        other = "smp" if protocol == "xftp" else "xftp"
        for kind, token in [(other, ticket(i)), (protocol, bytes(32))]:
            try:
                destination(kind, token)
            except ValueError:
                continue
            raise ValueError("unexpected grant")


if __name__ == "__main__":
    test_policy()
    if sys.argv[1] == "gateway":
        asyncio.run(gateway())
    elif sys.argv[1] in ("veilid", "lokinet"):
        probe(sys.argv[1], int(sys.argv[2]))
    elif sys.argv[1] != "test":
        raise ValueError("mode")
