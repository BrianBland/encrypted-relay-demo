#!/usr/bin/env bash
# Test the encrypted relay RPC endpoints
#
# Usage:
#   ./scripts/test_relay_rpc.sh [L2_RPC_URL]
#
# If no URL is provided, fetches from Kurtosis enclave.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../devnet/config.env"

: "${ENCLAVE:=encrypted-relay-demo}"

# Get L2 RPC URL for a given node
get_l2_rpc_url() {
  local node="${1:-op-el-1-op-reth-op-node-op-kurtosis}"
  local rpc_endpoint
  rpc_endpoint=$(kurtosis port print "$ENCLAVE" "$node" rpc 2>/dev/null || echo "")

  if [ -z "$rpc_endpoint" ]; then
    echo "Error: Could not get RPC port for $node" >&2
    return 1
  fi

  if [[ "$rpc_endpoint" == http://* ]] || [[ "$rpc_endpoint" == https://* ]]; then
    echo "$rpc_endpoint"
  else
    echo "http://$rpc_endpoint"
  fi
}

# Use provided URL or discover from Kurtosis
if [ $# -gt 0 ]; then
  L2_RPC_URL="$1"
else
  echo "Discovering L2 RPC endpoints from Kurtosis enclave: $ENCLAVE"
  echo ""

  # Try to find op-reth services
  SERVICES=$(kurtosis enclave inspect "$ENCLAVE" 2>/dev/null | grep -oE "op-el-[0-9]+-op-reth[^ ]*" || echo "")

  if [ -z "$SERVICES" ]; then
    echo "Error: No op-reth services found in enclave $ENCLAVE" >&2
    echo "Make sure devnet is running: just devnet-up" >&2
    exit 1
  fi

  echo "Found L2 EL services:"
  echo "$SERVICES" | while read -r svc; do
    url=$(kurtosis port print "$ENCLAVE" "$svc" rpc 2>/dev/null || echo "unavailable")
    echo "  $svc -> $url"
  done
  echo ""

  # Use the first service (sequencer)
  FIRST_SERVICE=$(echo "$SERVICES" | head -n 1)
  L2_RPC_URL=$(get_l2_rpc_url "$FIRST_SERVICE")
  echo "Using: $L2_RPC_URL (from $FIRST_SERVICE)"
fi

echo ""
echo "============================================"
echo "Testing Encrypted Relay RPC Endpoints"
echo "============================================"
echo "RPC URL: $L2_RPC_URL"
echo ""

# Test 1: Check if the RPC is reachable
echo "1. Testing RPC connectivity..."
if ! curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_chainId","params":[],"id":1}' \
  "$L2_RPC_URL" | grep -q "result"; then
  echo "   ERROR: RPC not reachable or not responding"
  exit 1
fi
echo "   OK: RPC is reachable"
echo ""

# Test 2: Get relay parameters
echo "2. Testing base_getRelayParameters..."
RELAY_PARAMS=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"base_getRelayParameters","params":[],"id":2}' \
  "$L2_RPC_URL")

echo "   Response:"
echo "$RELAY_PARAMS" | jq '.' 2>/dev/null || echo "$RELAY_PARAMS"
echo ""

# Check if we got an error (method not found means relay RPC isn't enabled)
if echo "$RELAY_PARAMS" | grep -q '"error"'; then
  ERROR_MSG=$(echo "$RELAY_PARAMS" | jq -r '.error.message' 2>/dev/null || echo "unknown error")
  echo "   ERROR: $ERROR_MSG"
  echo ""
  echo "   This likely means the encrypted relay RPC module is not enabled."
  echo "   Check that --enable-relay is passed to the node."
  exit 1
fi

# Parse the encryption pubkey for the test transaction
ENCRYPTION_PUBKEY=$(echo "$RELAY_PARAMS" | jq -r '.result.encryptionPubkey' 2>/dev/null || echo "")
POW_DIFFICULTY=$(echo "$RELAY_PARAMS" | jq -r '.result.powDifficulty' 2>/dev/null || echo "0")

if [ -z "$ENCRYPTION_PUBKEY" ] || [ "$ENCRYPTION_PUBKEY" = "null" ]; then
  echo "   WARNING: Could not parse encryptionPubkey from response"
else
  echo "   Parsed encryption pubkey: $ENCRYPTION_PUBKEY"
  echo "   Parsed PoW difficulty: $POW_DIFFICULTY"
fi
echo ""

# Test 3: Send an encrypted transaction (will fail validation but tests the endpoint)
echo "3. Testing base_sendEncryptedTransaction..."
echo "   (Sending invalid request to verify endpoint exists)"

# Create a minimal invalid request to test the endpoint
SEND_RESULT=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{
    "jsonrpc": "2.0",
    "method": "base_sendEncryptedTransaction",
    "params": [{
      "encryptedPayload": "0x0102030405060708091011121314151617181920212223242526272829303132333435363738394041424344454647484950515253545556575859606162",
      "powNonce": 0,
      "encryptionPubkey": "0x0000000000000000000000000000000000000000000000000000000000000000"
    }],
    "id": 3
  }' \
  "$L2_RPC_URL")

echo "   Response:"
echo "$SEND_RESULT" | jq '.' 2>/dev/null || echo "$SEND_RESULT"
echo ""

# Check the response
if echo "$SEND_RESULT" | grep -q '"error"'; then
  ERROR_MSG=$(echo "$SEND_RESULT" | jq -r '.error.message' 2>/dev/null || echo "")
  if echo "$ERROR_MSG" | grep -qi "method not found"; then
    echo "   ERROR: base_sendEncryptedTransaction method not found"
    exit 1
  fi
  echo "   Got error response (expected for invalid request): $ERROR_MSG"
elif echo "$SEND_RESULT" | grep -q '"accepted":false'; then
  ERROR_MSG=$(echo "$SEND_RESULT" | jq -r '.result.error' 2>/dev/null || echo "validation failed")
  echo "   OK: Endpoint exists, rejected invalid request: $ERROR_MSG"
elif echo "$SEND_RESULT" | grep -q '"accepted":true'; then
  echo "   UNEXPECTED: Request was accepted (PoW difficulty may be 0)"
else
  echo "   WARNING: Unexpected response format"
fi

echo ""
echo "============================================"
echo "Summary"
echo "============================================"

if echo "$RELAY_PARAMS" | grep -q '"encryptionPubkey"'; then
  echo "✓ base_getRelayParameters: WORKING"
else
  echo "✗ base_getRelayParameters: NOT WORKING"
fi

if echo "$SEND_RESULT" | grep -q '"accepted"' || echo "$SEND_RESULT" | grep -q '"commitment"'; then
  echo "✓ base_sendEncryptedTransaction: WORKING"
else
  echo "✗ base_sendEncryptedTransaction: NOT WORKING"
fi

echo ""
echo "Next steps:"
echo "  - To send a valid encrypted transaction, use scripts/send_encrypted_tx.py (TODO)"
echo "  - To watch relay logs: just relay-logs op-el-1-op-reth-op-node-op-kurtosis op-el-2-op-reth-op-node-op-kurtosis"
