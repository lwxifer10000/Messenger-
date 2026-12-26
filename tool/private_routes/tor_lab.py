"""Run OnionLink and the JVM Bramble probe on a disposable, loopback-only Tor network.

Use a directory containing tor and tor-gencert, and a JVM classpath containing
the compiled BriarTorLab.kt and its dependencies. Run from the repository root.
"""
import argparse
from pathlib import Path
import secrets
import subprocess as sp
import socket
import tempfile
import time


def authority(binary, root):
    keys = root / "keys"
    keys.mkdir(mode=0o700, parents=True)
    sp.run([binary / "tor-gencert", "--create-identity-key", "--passphrase-fd", "0",
            "-i", "authority_identity_key", "-s", "authority_signing_key",
            "-c", "authority_certificate", "-m", "1"],
           input=(secrets.token_hex(24) + "\n").encode(), cwd=keys, check=True)
    cert = (keys / "authority_certificate").read_text()
    v3 = next(line.split()[1] for line in cert.splitlines() if line.startswith("fingerprint "))
    sp.run([binary / "tor", "--list-fingerprint", "--DataDirectory", root,
            "--ORPort", "127.0.0.1:39100", "--Nickname", "test0",
            "--Address", "127.0.0.1", "--SocksPort", "0"], stdout=sp.DEVNULL, check=True)
    fingerprint = (root / "fingerprint").read_text().split()[1]
    return f"DirAuthority test0 orport=39100 v3ident={v3} 127.0.0.1:39200 {fingerprint}"


def config(path, i, auth):
    lines = [f"DataDirectory {path}", "TestingTorNetwork 1", auth, "AvoidDiskWrites 1",
             "NumCPUs 1", "ConnLimit 256", "EnforceDistinctSubnets 0", "Log notice stdout"]
    if i < 8:
        lines.extend(["SocksPort 0", f"Nickname test{i}", f"ORPort 127.0.0.1:{39100+i}",
                      f"DirPort 127.0.0.1:{39200+i}", "Address 127.0.0.1",
                      "ExitRelay 0", "AssumeReachable 1"])
    else:
        lines.extend([f"SocksPort 127.0.0.1:{39300+i} OnionTrafficOnly",
                      f"ControlPort 127.0.0.1:{39400+i}", "CookieAuthentication 1", "ClientOnly 1"])
    if i == 0:
        lines.extend(["AuthoritativeDirectory 1", "V3AuthoritativeDirectory 1",
                      "ContactInfo lab@example.invalid", "V3AuthVotingInterval 20 seconds",
                      "V3AuthVoteDelay 4 seconds", "V3AuthDistDelay 4 seconds",
                      "TestingV3AuthInitialVotingInterval 20 seconds",
                      "TestingV3AuthInitialVoteDelay 4 seconds", "TestingV3AuthInitialDistDelay 4 seconds",
                      "TestingDirAuthVoteHSDir 127.0.0.0/8", "TestingDirAuthVoteGuard 127.0.0.0/8"])
    return "\n".join(lines) + "\n"


def start_circuit(root, client):
    # This lab has no exits. Ask the otherwise idle client to build an
    # internal circuit before testing service publication, as Android waits
    # for status/circuit-established before calling ADD_ONION.
    with socket.create_connection(("127.0.0.1", 39400 + client), timeout=5) as control:
        reader = control.makefile("rb")
        cookie = (root / str(client) / "control_auth_cookie").read_bytes()
        control.sendall(b"AUTHENTICATE " + cookie.hex().encode() + b"\r\n")
        if not reader.readline().startswith(b"250 "):
            raise RuntimeError("Tor cookie rejected")
        control.sendall(b"GETCONF TestingTorNetwork\r\n")
        if reader.readline().strip() != b"250 TestingTorNetwork=1":
            raise RuntimeError("TestingTorNetwork required")
        nodes = range(1, 4) if client == 8 else range(4, 7)
        ids = [(root / str(i) / "fingerprint").read_text().split()[1] for i in nodes]
        control.sendall(b"EXTENDCIRCUIT 0 " + ",".join(ids).encode() + b"\r\n")
        if not reader.readline().startswith(b"250 "):
            raise RuntimeError("Cannot build isolated test circuit")


def run(binary, root, classpath):
    nodes = []
    auth = authority(binary, root / "0")
    try:
        for i in range(10):
            path = root / str(i)
            path.mkdir(mode=0o700, exist_ok=True)
            (path / "torrc").write_text(config(path, i, auth))
            with (path / "log").open("w") as log:
                nodes.append(sp.Popen([binary / "tor", "-f", path / "torrc"],
                                      stdout=log, stderr=sp.STDOUT))
            time.sleep(0.15)
        for _ in range(180):
            if any(p.poll() is not None for p in nodes):
                raise RuntimeError("Tor node stopped. Check Tor version and loopback ports")
            if all(any(f"Bootstrapped {stage}%" in (root / i / "log").read_text()
                       for stage in (95, 100)) for i in ("8", "9")):
                break
            time.sleep(1)
        else:
            raise TimeoutError("Tor lab bootstrap")
        for i in (8, 9):
            start_circuit(root, i)
        for _ in range(100):
            if all("Bootstrapped 100%" in (root / i / "log").read_text() for i in ("8", "9")):
                print("PASS both Tor clients bootstrapped", flush=True)
                break
            time.sleep(1)
        else:
            raise TimeoutError("Tor circuits not ready")
        sp.run(["dart", "tool/private_routes/onion_lab.dart", root], check=True, timeout=260)
        sp.run(["java", "-cp", classpath, "io.github.nahida4479.ripplo.bridge.BriarTorLabKt",
                root], check=True, timeout=625)
    finally:
        for p in nodes:
            p.terminate()
        for p in nodes:
            try:
                p.wait(timeout=10)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary_dir", type=Path)
    parser.add_argument("classpath")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="messenger-tor-") as directory:
        run(args.binary_dir.resolve(), Path(directory), args.classpath)
