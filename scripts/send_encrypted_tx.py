#!/usr/bin/env python3
"""
Send an encrypted transaction to test the relay decryption flow.

This script:
1. Creates a real signed EIP-1559 transaction
2. Encrypts it using ECIES (X25519 + ChaCha20-Poly1305)
3. Computes proof-of-work if required
4. Sends via base_sendEncryptedTransaction RPC
5. Optionally waits for the transaction receipt

Usage:
    python3 scripts/send_encrypted_tx.py [--rpc-url URL] [--wait]
"""

import argparse
import hashlib
import json
import secrets
import sys
import time
import urllib.request

# Check for required libraries
try:
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
    from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    from cryptography.hazmat.primitives import hashes
except ImportError:
    print("Error: 'cryptography' library required. Install with: pip install cryptography", file=sys.stderr)
    sys.exit(1)

try:
    from eth_account import Account
    from eth_account._utils.legacy_transactions import serializable_unsigned_transaction_from_dict
    import rlp
except ImportError:
    print("Error: 'eth-account' library required. Install with: pip install eth-account", file=sys.stderr)
    sys.exit(1)

# HKDF info string (must match Rust implementation)
HKDF_INFO = b"base-encrypted-relay-v1"

# Funded dev account from Kurtosis devnet
# This is a well-known test account with prefunded balance
DEV_PRIVATE_KEY = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
DEV_ADDRESS = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"


def encrypt_ecies(recipient_pubkey_bytes: bytes, plaintext: bytes) -> bytes:
    """
    Encrypt using ECIES (X25519 + ChaCha20-Poly1305).

    Returns: ephemeral_pubkey (32) || nonce (12) || ciphertext || tag (16)
    """
    # Generate ephemeral keypair
    ephemeral_private = X25519PrivateKey.generate()
    ephemeral_public = ephemeral_private.public_key()
    ephemeral_public_bytes = ephemeral_public.public_bytes_raw()

    # Load recipient public key
    recipient_public = X25519PublicKey.from_public_bytes(recipient_pubkey_bytes)

    # Perform X25519 key exchange
    shared_secret = ephemeral_private.exchange(recipient_public)

    # Derive symmetric key using HKDF
    hkdf = HKDF(
        algorithm=hashes.SHA256(),
        length=32,
        salt=None,
        info=HKDF_INFO,
    )
    symmetric_key = hkdf.derive(shared_secret)

    # Generate random nonce
    nonce = secrets.token_bytes(12)

    # Encrypt with ChaCha20-Poly1305
    cipher = ChaCha20Poly1305(symmetric_key)
    ciphertext = cipher.encrypt(nonce, plaintext, None)  # ciphertext includes tag

    # Assemble output
    return ephemeral_public_bytes + nonce + ciphertext


def compute_pow(payload: bytes, difficulty: int) -> int:
    """
    Compute proof-of-work nonce.

    Finds nonce such that SHA256(payload || nonce_le) has at least `difficulty` leading zero bits.
    """
    if difficulty == 0:
        return 0

    for nonce in range(2**64):
        h = hashlib.sha256(payload + nonce.to_bytes(8, 'little')).digest()
        leading_zeros = count_leading_zero_bits(h)
        if leading_zeros >= difficulty:
            return nonce

    return 0


def count_leading_zero_bits(data: bytes) -> int:
    """Count leading zero bits in a byte array."""
    zeros = 0
    for byte in data:
        if byte == 0:
            zeros += 8
        else:
            zeros += (8 - byte.bit_length())
            break
    return zeros


def rpc_call(url: str, method: str, params: list) -> dict:
    """Make a JSON-RPC call."""
    payload = {
        "jsonrpc": "2.0",
        "method": method,
        "params": params,
        "id": 1,
    }

    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode('utf-8'),
        headers={"Content-Type": "application/json"},
    )

    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode('utf-8'))


def get_nonce(url: str, address: str) -> int:
    """Get the nonce for an address."""
    response = rpc_call(url, "eth_getTransactionCount", [address, "latest"])
    return int(response["result"], 16)


def get_chain_id(url: str) -> int:
    """Get the chain ID."""
    response = rpc_call(url, "eth_chainId", [])
    return int(response["result"], 16)


def get_gas_price(url: str) -> tuple:
    """Get current gas prices (maxFeePerGas, maxPriorityFeePerGas)."""
    # Get base fee from latest block
    response = rpc_call(url, "eth_getBlockByNumber", ["latest", False])
    base_fee = int(response["result"]["baseFeePerGas"], 16)

    # Use a simple priority fee
    priority_fee = 1_000_000_000  # 1 gwei
    max_fee = base_fee * 2 + priority_fee

    return max_fee, priority_fee


def get_tx_receipt(url: str, tx_hash: str) -> dict:
    """Get transaction receipt."""
    response = rpc_call(url, "eth_getTransactionReceipt", [tx_hash])
    return response.get("result")


def create_signed_transaction(rpc_url: str, to_address: str = None, value_wei: int = 1000) -> bytes:
    """
    Create a real signed EIP-1559 transaction.

    Returns the RLP-encoded signed transaction bytes.
    """
    account = Account.from_key(DEV_PRIVATE_KEY)

    # Get transaction parameters
    nonce = get_nonce(rpc_url, DEV_ADDRESS)
    chain_id = get_chain_id(rpc_url)
    max_fee, priority_fee = get_gas_price(rpc_url)

    # Default to sending to self if no address specified
    if to_address is None:
        to_address = DEV_ADDRESS

    tx = {
        "type": 2,  # EIP-1559
        "chainId": chain_id,
        "nonce": nonce,
        "to": to_address,
        "value": value_wei,
        "gas": 21000,  # Standard ETH transfer
        "maxFeePerGas": max_fee,
        "maxPriorityFeePerGas": priority_fee,
        "data": b"",
    }

    # Sign the transaction
    signed = account.sign_transaction(tx)

    return signed.raw_transaction, signed.hash.hex(), tx


def main():
    parser = argparse.ArgumentParser(description="Send an encrypted transaction to test relay")
    parser.add_argument("--rpc-url", default="http://127.0.0.1:55080", help="L2 RPC URL")
    parser.add_argument("--to", default=None, help="Destination address (default: send to self)")
    parser.add_argument("--value", type=int, default=1000, help="Value in wei (default: 1000)")
    parser.add_argument("--wait", action="store_true", help="Wait for transaction receipt")
    parser.add_argument("--timeout", type=int, default=30, help="Timeout in seconds for --wait")
    parser.add_argument("--verbose", "-v", action="store_true", help="Verbose output")
    parser.add_argument("--test-payload", action="store_true", help="Use test payload instead of real tx")
    args = parser.parse_args()

    print("=" * 60)
    print("Encrypted Transaction Relay Test")
    print("=" * 60)
    print(f"RPC URL: {args.rpc_url}")
    print()

    # Step 1: Get relay parameters
    print("1. Fetching relay parameters...")
    try:
        params_response = rpc_call(args.rpc_url, "base_getRelayParameters", [])
    except Exception as e:
        print(f"   ERROR: Failed to fetch parameters: {e}")
        sys.exit(1)

    if "error" in params_response:
        print(f"   ERROR: {params_response['error']}")
        sys.exit(1)

    params = params_response["result"]
    encryption_pubkey_hex = params["encryptionPubkey"]
    pow_difficulty = params["powDifficulty"]

    print(f"   Encryption pubkey: {encryption_pubkey_hex}")
    print(f"   PoW difficulty: {pow_difficulty}")
    print()

    # Parse encryption pubkey
    encryption_pubkey = bytes.fromhex(encryption_pubkey_hex[2:])  # Remove 0x prefix

    # Step 2: Prepare the transaction payload
    print("2. Preparing transaction payload...")

    if args.test_payload:
        # Use test payload for basic verification
        raw_tx = b"test_encrypted_transaction_payload_for_relay_demo"
        tx_hash_expected = None
        print(f"   Using test payload ({len(raw_tx)} bytes): {raw_tx[:50]}...")
    else:
        # Create a real signed transaction
        try:
            raw_tx, tx_hash_expected, tx_details = create_signed_transaction(
                args.rpc_url,
                to_address=args.to,
                value_wei=args.value
            )
            print(f"   Created EIP-1559 transaction:")
            print(f"   - From: {DEV_ADDRESS}")
            print(f"   - To: {tx_details['to']}")
            print(f"   - Value: {tx_details['value']} wei")
            print(f"   - Nonce: {tx_details['nonce']}")
            print(f"   - Chain ID: {tx_details['chainId']}")
            print(f"   - Expected tx hash: 0x{tx_hash_expected}")
            print(f"   - Raw tx size: {len(raw_tx)} bytes")
        except Exception as e:
            print(f"   ERROR: Failed to create transaction: {e}")
            sys.exit(1)
    print()

    # Step 3: Encrypt the transaction
    print("3. Encrypting transaction with sequencer's public key...")
    encrypted_payload = encrypt_ecies(encryption_pubkey, raw_tx)
    print(f"   Encrypted payload size: {len(encrypted_payload)} bytes")
    print(f"   Format: ephemeral_pubkey(32) + nonce(12) + ciphertext({len(raw_tx)}) + tag(16)")
    if args.verbose:
        print(f"   Encrypted (hex): 0x{encrypted_payload.hex()[:100]}...")
    print()

    # Step 4: Compute proof-of-work
    print(f"4. Computing proof-of-work (difficulty={pow_difficulty})...")
    pow_start = time.time()
    pow_nonce = compute_pow(encrypted_payload, pow_difficulty)
    pow_elapsed_ms = (time.time() - pow_start) * 1000
    # Compute the PoW hash to display leading zeros
    pow_hash = hashlib.sha256(encrypted_payload + pow_nonce.to_bytes(8, 'little')).digest()
    pow_hash_hex = "0x" + pow_hash.hex()
    print(f"   PoW nonce: {pow_nonce}")
    print(f"   PoW hash: {pow_hash_hex}")
    print(f"   PoW time: {pow_elapsed_ms:.1f}ms")
    print()

    # Step 5: Send the encrypted transaction
    print("5. Sending encrypted transaction...")
    request = {
        "encryptedPayload": "0x" + encrypted_payload.hex(),
        "powNonce": pow_nonce,
        "encryptionPubkey": encryption_pubkey_hex,
    }

    if args.verbose:
        print(f"   Request: {json.dumps(request, indent=2)}")

    try:
        send_response = rpc_call(args.rpc_url, "base_sendEncryptedTransaction", [request])
    except Exception as e:
        print(f"   ERROR: Failed to send: {e}")
        sys.exit(1)

    print()
    print("=" * 60)
    print("Response:")
    print("=" * 60)
    print(json.dumps(send_response, indent=2))
    print()

    # Analyze response
    if "error" in send_response:
        print("❌ RPC Error:", send_response["error"])
        sys.exit(1)

    result = send_response.get("result", {})
    if result.get("accepted"):
        print("✅ Transaction ACCEPTED")
        print(f"   Commitment: {result.get('commitment')}")

        # Wait for receipt if requested
        if args.wait and tx_hash_expected and not args.test_payload:
            print()
            print(f"6. Waiting for transaction receipt (timeout: {args.timeout}s)...")
            tx_hash = f"0x{tx_hash_expected}"
            start_time = time.time()

            while time.time() - start_time < args.timeout:
                receipt = get_tx_receipt(args.rpc_url, tx_hash)
                if receipt:
                    print()
                    print("=" * 60)
                    print("Transaction Receipt:")
                    print("=" * 60)
                    print(f"   Transaction Hash: {receipt['transactionHash']}")
                    print(f"   Block Number: {int(receipt['blockNumber'], 16)}")
                    print(f"   Block Hash: {receipt['blockHash']}")
                    print(f"   Gas Used: {int(receipt['gasUsed'], 16)}")
                    print(f"   Status: {'Success' if receipt['status'] == '0x1' else 'Failed'}")
                    print()
                    print("✅ Transaction confirmed on-chain!")
                    break
                time.sleep(0.5)
            else:
                print(f"   ⚠️  Timeout waiting for receipt. Check manually:")
                print(f"   curl -X POST -H 'Content-Type: application/json' \\")
                print(f"     -d '{{\"jsonrpc\":\"2.0\",\"method\":\"eth_getTransactionReceipt\",\"params\":[\"{tx_hash}\"],\"id\":1}}' \\")
                print(f"     {args.rpc_url}")
        else:
            print()
            print("Next steps:")
            print("  - Check sequencer logs for decryption/pool submission:")
            print("    kurtosis service logs encrypted-relay-demo op-el-2151908-node0-op-reth | grep -i relay")
            if tx_hash_expected:
                print(f"  - Check transaction receipt:")
                print(f"    curl -X POST -H 'Content-Type: application/json' \\")
                print(f"      -d '{{\"jsonrpc\":\"2.0\",\"method\":\"eth_getTransactionReceipt\",\"params\":[\"0x{tx_hash_expected}\"],\"id\":1}}' \\")
                print(f"      {args.rpc_url}")
    else:
        print("❌ Transaction REJECTED")
        print(f"   Error: {result.get('error')}")
        print(f"   Commitment: {result.get('commitment')}")


if __name__ == "__main__":
    main()
