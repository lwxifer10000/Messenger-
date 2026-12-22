"""Cross-check synthetic JVM rendezvous addresses with cryptography and libsodium."""
import base64
import ctypes
import ctypes.util
import hashlib
import struct
import subprocess
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, x25519


def public(key):
    return key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def derive(key, *parts):
    h = hashlib.blake2b(key=key, digest_size=32)
    for part in parts:
        h.update(struct.pack(">I", len(part)))
        h.update(part)
    return h.digest()


def encode(raw):
    return base64.b32encode(raw).rstrip(b"=").lower().decode()


def onion(seed):
    pub = public(ed25519.Ed25519PrivateKey.from_private_bytes(seed))
    checksum = hashlib.sha3_256(b".onion checksum" + pub + b"\x03").digest()[:2]
    return encode(pub + checksum + b"\x03")


def check(command):
    sodium = ctypes.CDLL(ctypes.util.find_library("sodium"))
    if sodium.sodium_init() < 0:
        raise RuntimeError("libsodium unavailable")
    salsa = sodium.crypto_stream_salsa20
    salsa.argtypes = [ctypes.c_void_p, ctypes.c_ulonglong, ctypes.c_char_p, ctypes.c_char_p]
    peer = x25519.X25519PrivateKey.generate()
    remote = public(peer)
    result = subprocess.check_output(command + ["briar://" + encode(bytes([0]) + remote)], text=True)
    records = result.splitlines()
    if len(records) != 32:
        raise ValueError("Expected 32 synthetic rendezvous records")
    for record in records:
        link, local, other = record.split()
        raw = base64.b32decode(link.removeprefix("briar://").upper() + "===")
        own = raw[1:]
        shared = peer.exchange(x25519.X25519PublicKey.from_public_bytes(own))
        master = derive(b"", b"org.briarproject.bramble.transport/STATIC_MASTER_KEY",
                        shared, *sorted([own, remote]))
        rendezvous = derive(master, b"org.briarproject.bramble.rendezvous/RENDEZVOUS_KEY", b"\x00")
        key = derive(rendezvous, b"org.briarproject.bramble.rendezvous/KEY_MATERIAL",
                     b"org.briarproject.bramble.tor")
        out = ctypes.create_string_buffer(64)
        if salsa(out, 64, bytes(8), key) != 0:
            raise RuntimeError("Salsa20 failed")
        expected = [onion(out.raw[:32]), onion(out.raw[32:])]
        if own > remote:
            expected.reverse()
        if raw[0] != 0 or [local, other] != expected:
            raise ValueError("Briar rendezvous disagreement")
    print("32 synthetic X25519 exchanges and 64 onion addresses match")


if __name__ == "__main__":
    check(sys.argv[1:])
