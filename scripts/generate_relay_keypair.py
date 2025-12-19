#!/usr/bin/env python3
"""
Generate an Ed25519 keypair and derive X25519 public key for the encrypted relay.

This script generates:
- Ed25519 secret key (32 bytes) - stored in keypair file
- Ed25519 public key (32 bytes) - for attestationPubkey in contract
- X25519 public key (32 bytes) - for encryptionPubkey in contract

The X25519 key is derived from Ed25519 using SHA-512 + clamping (libsodium style).
"""

import hashlib
import secrets
import sys
from pathlib import Path

def clamp_scalar(scalar: bytes) -> bytes:
    """Apply X25519 clamping to a 32-byte scalar."""
    b = bytearray(scalar)
    b[0] &= 248
    b[31] &= 127
    b[31] |= 64
    return bytes(b)

def ed25519_secret_to_x25519_secret(ed25519_secret: bytes) -> bytes:
    """Derive X25519 secret key from Ed25519 secret key (libsodium style)."""
    # SHA-512 hash the Ed25519 secret
    h = hashlib.sha512(ed25519_secret).digest()
    # Take first 32 bytes and clamp
    return clamp_scalar(h[:32])

def x25519_public_from_secret(secret: bytes) -> bytes:
    """Compute X25519 public key from secret key."""
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
    private_key = X25519PrivateKey.from_private_bytes(secret)
    return private_key.public_key().public_bytes_raw()

def ed25519_public_from_secret(secret: bytes) -> bytes:
    """Compute Ed25519 public key from secret key."""
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    private_key = Ed25519PrivateKey.from_private_bytes(secret)
    return private_key.public_key().public_bytes_raw()

def main():
    # Check for cryptography library
    try:
        from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    except ImportError:
        print("Error: 'cryptography' library required. Install with: pip install cryptography", file=sys.stderr)
        sys.exit(1)

    # Generate or load Ed25519 secret key
    if len(sys.argv) > 1 and sys.argv[1] == "--deterministic":
        # Use a fixed seed for reproducible devnet (NOT FOR PRODUCTION)
        seed = b"encrypted-relay-demo-devnet-key!"  # Exactly 32 bytes
        ed25519_secret = seed
        print("Using deterministic devnet key (NOT FOR PRODUCTION)", file=sys.stderr)
    else:
        ed25519_secret = secrets.token_bytes(32)
        print("Generated random keypair", file=sys.stderr)

    # Derive keys
    ed25519_pubkey = ed25519_public_from_secret(ed25519_secret)
    x25519_secret = ed25519_secret_to_x25519_secret(ed25519_secret)
    x25519_pubkey = x25519_public_from_secret(x25519_secret)

    # Output
    print(f"ED25519_SECRET=0x{ed25519_secret.hex()}")
    print(f"ED25519_PUBKEY=0x{ed25519_pubkey.hex()}")
    print(f"X25519_PUBKEY=0x{x25519_pubkey.hex()}")

    # Also output as bytes32 for Solidity (same format, just confirming)
    print(f"")
    print(f"# For EncryptedRelayConfig contract constructor:")
    print(f"# encryptionPubkey (X25519): 0x{x25519_pubkey.hex()}")
    print(f"# attestationPubkey (Ed25519): 0x{ed25519_pubkey.hex()}")

if __name__ == "__main__":
    main()
