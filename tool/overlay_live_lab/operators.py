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
# No test-only SMP7 or disabled legacy SMP4-6 endpoints.
PRESETS = [
    ("smp", "0YuTwO05YJWS8rkjn9eLJDjQhFKvIYd8d4xG8X1blIU=", "smp8.simplex.im", "beccx4yfxxbvyhqypaavemqurytl6hozr47wfc7uuecacjqdvwpw2xid.onion"),
    ("smp", "SkIkI6EPd2D63F4xFKfHk7I1UGZVNn6k1QWZ5rcyr6w=", "smp9.simplex.im", "jssqzccmrcws6bhmn77vgmhfjmhwlyr3u7puw4erkyoosywgl67slqqd.onion"),
    ("smp", "6iIcWT_dF2zN_w5xzZEY7HI2Prbh3ldP07YTyDexPjE=", "smp10.simplex.im", "rb2pbttocvnbrngnwziclp2f4ckjq65kebafws6g4hy22cdaiv5dwjqd.onion"),
    ("smp", "1OwYGt-yqOfe2IyVHhxz3ohqo3aCCMjtB-8wn4X_aoY=", "smp11.simplex.im", "6ioorbm6i3yxmuoezrhjk6f6qgkc4syabh7m3so74xunb5nzr4pwgfqd.onion"),
    ("smp", "UkMFNAXLXeAAe0beCa4w6X_zp18PwxSaSjY17BKUGXQ=", "smp12.simplex.im", "ie42b5weq7zdkghocs3mgxdjeuycheeqqmksntj57rmejagmg4eor5yd.onion"),
    ("smp", "enEkec4hlR3UtKx2NMpOUK_K4ZuDxjWBO1d9Y4YXVaA=", "smp14.simplex.im", "aspkyu2sopsnizbyfabtsicikr2s4r3ti35jogbcekhm3fsoeyjvgrid.onion"),
    ("smp", "h--vW7ZSkXPeOUpfxlFGgauQmXNFOzGoizak7Ult7cw=", "smp15.simplex.im", "oauu4bgijybyhczbnxtlggo6hiubahmeutaqineuyy23aojpih3dajad.onion"),
    ("smp", "hejn2gVIqNU6xjtGM3OwQeuk8ZEbDXVJXAlnSBJBWUA=", "smp16.simplex.im", "p3ktngodzi6qrf7w64mmde3syuzrv57y55hxabqcq3l5p6oi7yzze6qd.onion"),
    ("smp", "ZKe4uxF4Z_aLJJOEsC-Y6hSkXgQS5-oc442JQGkyP8M=", "smp17.simplex.im", "ogtwfxyi3h2h5weftjjpjmxclhb5ugufa5rcyrmg7j4xlch7qsr5nuqd.onion"),
    ("smp", "PtsqghzQKU83kYTlQ1VKg996dW4Cw4x_bvpKmiv8uns=", "smp18.simplex.im", "lyqpnwbs2zqfr45jqkncwpywpbtq7jrhxnib5qddtr6npjyezuwd3nqd.onion"),
    ("smp", "N_McQS3F9TGoh4ER0QstUf55kGnNSd-wXfNPZ7HukcM=", "smp19.simplex.im", "i53bbtoqhlc365k6kxzwdp5w3cdt433s7bwh3y32rcbml2vztiyyz5id.onion"),
    ("smp", "xQW_ufMkGE20UrTlBl8QqceG1tbuylXhr9VOLPyRJmw=", "smp1.simplexonflux.com", "qb4yoanyl4p7o33yrknv4rs6qo7ugeb2tu2zo66sbebezs4cpyosarid.onion"),
    ("smp", "LDnWZVlAUInmjmdpQQoIo6FUinRXGe0q3zi5okXDE4s=", "smp2.simplexonflux.com", "yiqtuh3q4x7hgovkomafsod52wvfjucdljqbbipg5sdssnklgongxbqd.onion"),
    ("smp", "1jne379u7IDJSxAvXbWb_JgoE7iabcslX0LBF22Rej0=", "smp3.simplexonflux.com", "a5lm4k7ufei66cdck6fy63r4lmkqy3dekmmb7jkfdm5ivi6kfaojshad.onion"),
    ("smp", "xmAmqj75I9mWrUihLUlI0ZuNLXlIwFIlHRq5Pb6cHAU=", "smp4.simplexonflux.com", "qpcz2axyy66u26hfdd2e23uohcf3y6c36mn7dcuilcgnwjasnrvnxjqd.onion"),
    ("smp", "rWvBYyTamuRCBYb_KAn-nsejg879ndhiTg5Sq3k0xWA=", "smp5.simplexonflux.com", "4ao347qwiuluyd45xunmii4skjigzuuox53hpdsgbwxqafd4yrticead.onion"),
    ("smp", "PN7-uqLBToqlf1NxHEaiL35lV2vBpXq8Nj8BW11bU48=", "smp6.simplexonflux.com", "hury6ot3ymebbr2535mlp7gcxzrjpc6oujhtfxcfh2m4fal4xw5fq6qd.onion"),
    ("xftp", "92Sctlc09vHl_nAqF2min88zKyjdYJ9mgxRCJns5K2U=", "xftp1.simplexonflux.com", "apl3pumq3emwqtrztykyyoomdx4dg6ysql5zek2bi3rgznz7ai3odkid.onion"),
    ("xftp", "YBXy4f5zU1CEhnbbCzVWTNVNsaETcAGmYqGNxHntiE8=", "xftp2.simplexonflux.com", "c5jjecisncnngysah3cz2mppediutfelco4asx65mi75d44njvua3xid.onion"),
    ("xftp", "ARQO74ZSvv2OrulRF3CdgwPz_AMy27r0phtLSq5b664=", "xftp3.simplexonflux.com", "dc4mohiubvbnsdfqqn7xhlhpqs5u4tjzp7xpz6v6corwvzvqjtaqqiqd.onion"),
    ("xftp", "ub2jmAa9U0uQCy90O-fSUNaYCj6sdhl49Jh3VpNXP58=", "xftp4.simplexonflux.com", "4qq5pzier3i4yhpuhcrhfbl6j25udc4czoyascrj4yswhodhfwev3nyd.onion"),
    ("xftp", "Rh19D5e4Eez37DEE9hAlXDB3gZa1BdFYJTPgJWPO9OI=", "xftp5.simplexonflux.com", "q7itltdn32hjmgcqwhow4tay5ijetng3ur32bolssw32fvc5jrwvozad.onion"),
    ("xftp", "0AznwoyfX8Od9T_acp1QeeKtxUi676IBIiQjXVwbdyU=", "xftp6.simplexonflux.com", "upvzf23ou6nrmaf3qgnhd6cn3d74tvivlmz3p7wdfwq6fhthjrjiiqid.onion"),
    ("xftp", "da1aH3nOT-9G8lV7bWamhxpDYdJ1xmW7j3JpGaDR5Ug=", "xftp1.simplex.im", "blisztokwh6alt5oem45f2eksm2xdowxszmhjesntcyolmhutoon7sid.onion"),
    ("xftp", "5vog2Imy1ExJB_7zDZrkV1KDWi96jYFyy9CL6fndBVw=", "xftp2.simplex.im", "jk6jybnel5hin2am5omd7g3hyvb4tfkyl7ea4vx5ldi7gpvz5ogqtcqd.onion"),
    ("xftp", "PYa32DdYNFWi0uZZOprWQoQpIk5qyjRJ3EF7bVpbsn8=", "xftp3.simplex.im", "pqhchr4bpkzef5wra4hnmzvppn5j5mjrpzkh5ixx6mhylnxxd6lmwnad.onion"),
    ("xftp", "k_GgQl40UZVV0Y4BX9ZTyMVqX5ZewcLW0waQIl7AYDE=", "xftp4.simplex.im", "q2lrjgiyo2efyweksavwxh3dlsrxetaxjztde2x5nateugrtrwzvmdid.onion"),
    ("xftp", "-bIo6o8wuVc4wpZkZD3tH-rCeYaeER_0lz1ffQcSJDs=", "xftp5.simplex.im", "2kikdbdhlrluburwt6q6rnoxvezcm2ifx2hj463jlunkeftlzm7hf3qd.onion"),
    ("xftp", "6nSvtY9pJn6PXWTAIMNl95E1Kk1vD7FM2TeOA64CFLg=", "xftp6.simplex.im", "tg3fmu6houq7vfqlsipm2qqzhtpgxesnuydqozx3khojxydhs53sbbyd.onion"),
]
ROOT = Path(os.environ["OVERLAY_LAB_ROOT"])
SECRET = bytes.fromhex(os.environ["OVERLAY_LAB_TOKEN"])
if len(SECRET) != 32:
    raise ValueError("invalid test secret")


def ticket(index, attempt=0):
    return hmac.digest(SECRET, b"public-fixture-v1" + bytes([index, attempt]), "sha256")


def destination(protocol, request):
    for i, (kind, _, _, onion) in enumerate(PRESETS):
        if kind != protocol:
            continue
        for attempt in range(3):
            if hmac.compare_digest(request, ticket(i, attempt)):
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
                if token in used:
                    raise ValueError("duplicate")
                used.add(token)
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


def probe(mode, i, attempt):
    from OpenSSL import SSL, crypto
    kind, fingerprint, host, _ = PRESETS[i]
    pin = base64.urlsafe_b64decode(fingerprint)
    start = time.monotonic()
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(24)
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
        sock.sendall(ticket(i, attempt))
        check(sock, b"\x01")
        # No application data. Independently validate the complete TLS chain
        # against the exact operator CA pin before reporting any success.
        ctx = SSL.Context(SSL.TLS_CLIENT_METHOD)
        ctx.set_min_proto_version(SSL.TLS1_2_VERSION)
        if kind == "xftp":
            ctx.set_alpn_protos([b"h2"])
        import select
        sock.setblocking(False)
        tls = SSL.Connection(ctx, sock)
        tls.set_connect_state()
        deadline = time.monotonic() + 24
        while True:
            try:
                tls.do_handshake()
                break
            except SSL.WantReadError:
                readers, writers = [sock], []
            except SSL.WantWriteError:
                readers, writers = [], [sock]
            left = deadline - time.monotonic()
            if left <= 0 or not any(select.select(readers, writers, [], left)):
                raise TimeoutError("TLS handshake timeout")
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
    if len(PRESETS) != 29 or len(set(ticket(i) for i in range(29))) != 29:
        raise ValueError("preset count")
    if len({ticket(i, a) for i in range(len(PRESETS)) for a in range(3)}) != 87:
        raise ValueError("ticket reuse")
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
        from OpenSSL import SSL
        index = int(sys.argv[2])
        for attempt in range(3):
            try:
                probe(sys.argv[1], index, attempt)
                break
            except (ConnectionError, TimeoutError, SSL.SysCallError) as error:
                print("transport failure", PRESETS[index][2], attempt + 1,
                      type(error).__name__, flush=True)
                if attempt == 2:
                    raise
                time.sleep(2 ** (attempt + 1))
    elif sys.argv[1] == "count":
        print(len(PRESETS))
    elif sys.argv[1] != "test":
        raise ValueError("mode")
