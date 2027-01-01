"""Verify the Android candidate's public operator catalog over local Tor.
No overlay service, remote gateway, SDK account, queue or application data.
"""
import base64
import hashlib
import hmac
from pathlib import Path
import re
import socket
import sys
import time
from OpenSSL import SSL, crypto

pattern = r"\(host: '([^']+)', onion: '([a-z2-7]{56}\.onion)',\s*pin: '([^']+)', file: (true|false)\)"
rows = re.findall(pattern, Path(sys.argv[1]).read_text())
legacy = {"smp4.simplex.im", "smp5.simplex.im", "smp6.simplex.im"}
active = [r for r in rows if r[0] not in legacy]
if len(rows) != 32 or len(active) != 29 or len({r[1] for r in active}) != 29:
    raise ValueError("unexpected SDK catalog")


def read(sock, n):
    buf = bytearray()
    while len(buf) < n:
        part = sock.recv(n - len(buf))
        if not part:
            raise ConnectionError("unexpected EOF")
        buf.extend(part)
    return bytes(buf)


def verify(row):
    host, name, pin, file = row
    port = 443 if file == "true" else 5223
    address = name.encode("ascii")
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(35)
        sock.connect(sys.argv[2])
        sock.sendall(b"\x05\x01\x00")
        if read(sock, 2) != b"\x05\x00":
            raise ValueError("SOCKS negotiation refused")
        sock.sendall(b"\x05\x01\x00\x03" + bytes([len(address)]) + address + port.to_bytes(2, "big"))
        reply = read(sock, 4)
        if reply[:3] != b"\x05\x00\x00":
            raise ConnectionError("onion dial failed")
        if reply[3] not in (1, 4):
            raise ValueError("unexpected SOCKS response")
        read(sock, 6 if reply[3] == 1 else 18)
        sock.setblocking(True)
        ctx = SSL.Context(SSL.TLS_CLIENT_METHOD)
        ctx.set_min_proto_version(SSL.TLS1_2_VERSION)
        if port == 443:
            ctx.set_alpn_protos([b"h2"])
        tls = SSL.Connection(ctx, sock)
        tls.set_connect_state()
        tls.do_handshake()
        chain = tls.get_peer_cert_chain()
        if not chain or len(chain) < 2:
            raise ValueError("operator CA missing")
        digest = hashlib.sha256(crypto.dump_certificate(crypto.FILETYPE_ASN1, chain[-1])).digest()
        if not hmac.compare_digest(digest, base64.urlsafe_b64decode(pin)):
            raise ValueError("operator CA mismatch")
        trust = crypto.X509Store()
        trust.add_cert(chain[-1])
        crypto.X509StoreContext(trust, chain[0], chain[1:-1]).verify_certificate()
        if port == 443 and tls.get_alpn_proto_negotiated() != b"h2":
            raise ValueError("missing HTTP/2")
        print("PASS", host, tls.get_protocol_version_name(), flush=True)


failed = []
for item in active:
    for attempt in range(3):
        try:
            verify(item)
            break
        except (ConnectionError, TimeoutError, SSL.SysCallError) as fault:
            print("transport", item[0], type(fault).__name__, attempt + 1, flush=True)
            if attempt == 2:
                failed.append(item[0])
            else:
                time.sleep(2 ** attempt)
if failed:
    raise SystemExit("unavailable: " + ", ".join(failed))
