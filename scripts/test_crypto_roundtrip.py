#!/usr/bin/env python3
"""
Test the ECIES encryption/decryption roundtrip using the devnet keys.

This verifies that our Python encryption matches what the Rust code expects.
"""

import hashlib
import sys

try:
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    from cryptography.hazmat.primitives import hashes
except ImportError:
    print("Error: 'cryptography' library required. Install with: pip install cryptography", file=sys.stderr)
    sys.exit(1)

# Must match Rust
HKDF_INFO = b"base-encrypted-relay-v1"

# Devnet keys from config.env
ED25519_SECRET_HEX = "656e637279707465642d72656c61792d64656d6f2d6465766e65742d6b657921"
ENCRYPTION_PUBKEY_HEX = "c8d28967ccd4cdcdd265e8a6303de68b24b6c8f60661af99de5d29e7fdf57d36"


def clamp_scalar(scalar: bytes) -> bytes:
    """Apply X25519 clamping to a 32-byte scalar."""
    b = bytearray(scalar)
    b[0] &= 248
    b[31] &= 127
    b[31] |= 64
    return bytes(b)


def ed25519_secret_to_x25519_secret(ed25519_secret: bytes) -> bytes:
    """Derive X25519 secret key from Ed25519 secret key (libsodium style)."""
    h = hashlib.sha512(ed25519_secret).digest()
    return clamp_scalar(h[:32])


def encrypt_ecies(recipient_pubkey_bytes: bytes, plaintext: bytes) -> bytes:
    """Encrypt using ECIES."""
    import secrets

    ephemeral_private = X25519PrivateKey.generate()
    ephemeral_public = ephemeral_private.public_key()
    ephemeral_public_bytes = ephemeral_public.public_bytes_raw()

    recipient_public = X25519PublicKey.from_public_bytes(recipient_pubkey_bytes)
    shared_secret = ephemeral_private.exchange(recipient_public)

    hkdf = HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=HKDF_INFO)
    symmetric_key = hkdf.derive(shared_secret)

    nonce = secrets.token_bytes(12)
    cipher = ChaCha20Poly1305(symmetric_key)
    ciphertext = cipher.encrypt(nonce, plaintext, None)

    return ephemeral_public_bytes + nonce + ciphertext


def decrypt_ecies(secret_key_bytes: bytes, ciphertext: bytes) -> bytes:
    """Decrypt using ECIES."""
    if len(ciphertext) < 32 + 12 + 16:
        raise ValueError("Ciphertext too short")

    ephemeral_pubkey_bytes = ciphertext[:32]
    nonce = ciphertext[32:44]
    encrypted_data = ciphertext[44:]

    ephemeral_public = X25519PublicKey.from_public_bytes(ephemeral_pubkey_bytes)
    static_secret = X25519PrivateKey.from_private_bytes(secret_key_bytes)
    shared_secret = static_secret.exchange(ephemeral_public)

    hkdf = HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=HKDF_INFO)
    symmetric_key = hkdf.derive(shared_secret)

    cipher = ChaCha20Poly1305(symmetric_key)
    plaintext = cipher.decrypt(nonce, encrypted_data, None)

    return plaintext


def main():
    print("=" * 60)
    print("ECIES Crypto Roundtrip Test (Devnet Keys)")
    print("=" * 60)
    print()

    # Load devnet keys
    ed25519_secret = bytes.fromhex(ED25519_SECRET_HEX)
    expected_x25519_pubkey = bytes.fromhex(ENCRYPTION_PUBKEY_HEX)

    print(f"Ed25519 secret (seed): {ed25519_secret}")
    print(f"Expected X25519 pubkey: 0x{expected_x25519_pubkey.hex()}")
    print()

    # Derive X25519 secret from Ed25519 (same as Rust keys.rs)
    x25519_secret = ed25519_secret_to_x25519_secret(ed25519_secret)
    print(f"Derived X25519 secret: 0x{x25519_secret.hex()}")

    # Compute X25519 public from secret
    x25519_private = X25519PrivateKey.from_private_bytes(x25519_secret)
    x25519_pubkey = x25519_private.public_key().public_bytes_raw()
    print(f"Computed X25519 pubkey: 0x{x25519_pubkey.hex()}")
    print()

    # Verify pubkey matches
    if x25519_pubkey == expected_x25519_pubkey:
        print("✅ X25519 public key matches expected!")
    else:
        print("❌ X25519 public key MISMATCH!")
        print(f"   Expected: 0x{expected_x25519_pubkey.hex()}")
        print(f"   Got:      0x{x25519_pubkey.hex()}")
        sys.exit(1)
    print()

    # Test encryption/decryption roundtrip
    print("-" * 60)
    print("Testing encryption/decryption roundtrip...")
    print("-" * 60)

    test_plaintext = b"Hello, encrypted relay! This is a test transaction."
    print(f"Plaintext: {test_plaintext}")
    print()

    # Encrypt with public key
    ciphertext = encrypt_ecies(x25519_pubkey, test_plaintext)
    print(f"Ciphertext length: {len(ciphertext)} bytes")
    print(f"  - Ephemeral pubkey: 32 bytes")
    print(f"  - Nonce: 12 bytes")
    print(f"  - Ciphertext + tag: {len(ciphertext) - 44} bytes")
    print()

    # Decrypt with secret key
    decrypted = decrypt_ecies(x25519_secret, ciphertext)
    print(f"Decrypted: {decrypted}")
    print()

    if decrypted == test_plaintext:
        print("✅ Decryption successful! Roundtrip verified.")
    else:
        print("❌ Decryption FAILED!")
        sys.exit(1)

    print()
    print("=" * 60)
    print("Summary")
    print("=" * 60)
    print("✅ Key derivation: Ed25519 → X25519 works correctly")
    print("✅ ECIES encryption/decryption: verified")
    print("✅ The Rust implementation should be able to decrypt our encrypted payloads")
    print()
    print("Note: The current RPC in sequencer mode accepts but doesn't decrypt.")
    print("To test actual decryption, we need to wire up the SequencerProcessor")
    print("or add decryption to the RPC handler.")


if __name__ == "__main__":
    main()
