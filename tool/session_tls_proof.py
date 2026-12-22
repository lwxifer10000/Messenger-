"""Build or verify a Session node's short-lived TLS attestation, offline.

Uses only public material. Signing must be performed separately by the operator.
"""
import argparse
import hashlib
from pathlib import Path
import sys
import time

from cryptography import x509
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey


def body(node, cert, start, end):
    if len(node) != 32 or not any(node) or not 0 < start < end <= start + 86400:
        raise ValueError("Invalid node or validity interval")
    der = cert.public_bytes(serialization.Encoding.DER)
    digest = hashlib.sha256(der).hexdigest()
    return f"Messenger-Session-TLS-v1\n{start}\n{end}\n{node.hex()}:{digest}\n".encode("ascii")


def manifest(node, payload, signature):
    Ed25519PublicKey.from_public_bytes(node).verify(signature, payload)
    return payload + signature.hex().encode("ascii") + b"\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("node", help="Ed25519 public key in hex")
    parser.add_argument("pem", type=Path, help="Public TLS certificate from node configuration")
    parser.add_argument("issued", type=int, help="Unix seconds")
    parser.add_argument("expires", type=int)
    parser.add_argument("--signature", type=Path, help="Detached raw Ed25519 signature")
    args = parser.parse_args()
    node = bytes.fromhex(args.node)
    cert = x509.load_pem_x509_certificate(args.pem.read_bytes())
    payload = body(node, cert, args.issued, args.expires)
    if args.signature:
        if not args.issued <= time.time() < args.expires:
            parser.error("Proof outside validity interval")
        payload = manifest(node, payload, args.signature.read_bytes())
    sys.stdout.buffer.write(payload)


if __name__ == "__main__":
    main()
