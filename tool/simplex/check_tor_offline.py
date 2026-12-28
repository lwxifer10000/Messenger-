"""Run Tor control/configuration checks with DisableNetwork and a private Unix socket."""
import argparse
import json
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time


def check(binary, transport, lines):
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        control = root / "control"
        plugin = f"{transport} socks5 127.0.0.1:12345"
        config = root / "torrc"
        config.write_text(
            f"DisableNetwork 1\nControlSocket {control}\nDataDirectory {root}\n"
            "ClientOnly 1\nSocksPort auto IsolateSOCKSAuth IsolateDestAddr IsolateDestPort\nHTTPTunnelPort 0\n"
            f"SafeLogging 1\nUseBridges 1\nClientTransportPlugin {plugin}\n"
            + "".join(f"Bridge {line}\n" for line in lines)
        )
        with subprocess.Popen([binary, "-f", str(config), "--DisableNetwork", "1"],
                              stdout=subprocess.DEVNULL) as process:
            try:
                for _ in range(100):
                    if control.exists() or process.poll() is not None:
                        break
                    time.sleep(.05)
                with socket.socket(socket.AF_UNIX) as sock:
                    sock.settimeout(4)
                    sock.connect(str(control))
                    with sock.makefile("rb") as reader:
                        def call(command):
                            sock.sendall((command + "\r\n").encode())
                            reply = []
                            while True:
                                line = reader.readline().decode().strip()
                                if not line.startswith("250"):
                                    raise ValueError(f"{command.split()[0]} failed")
                                reply.append(line[4:])
                                if line[3] == " ":
                                    return reply
                        call("AUTHENTICATE")
                        for name, value in (("DisableNetwork", "1"), ("UseBridges", "1"),
                                            ("ClientTransportPlugin", plugin)):
                            if call(f"GETCONF {name}") != [f"{name}={value}"]:
                                raise ValueError(name)
                        if sorted(call("GETCONF UseBridges ClientTransportPlugin")) != [
                                f"ClientTransportPlugin={plugin}", "UseBridges=1"]:
                            raise ValueError("Bridge control readback mismatch")
                        response = call("ADD_ONION NEW:ED25519-V3 Flags=DiscardPK Port=443,127.0.0.1:12346")
                        if not re.fullmatch(r"ServiceID=[a-z2-7]{56}", response[0]) or response[1:] != ["OK"]:
                            raise ValueError("unexpected onion response")
                        call("DEL_ONION " + response[0].split("=")[1])
                        print(transport, "configuration and ephemeral onion OK (offline)")
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary")
    parser.add_argument("bridges", type=Path)
    args = parser.parse_args()
    bridges = json.loads(args.bridges.read_text())
    for method in ("obfs4", "snowflake"):
        check(args.binary, method, bridges[method])
    check(args.binary, "meek_lite", bridges["meek"])
    check(args.binary, "webtunnel", [
        "webtunnel [2001:db8::1]:443 " + "A" * 40 + " url=https://example.org/path ver=0.0.1"])
