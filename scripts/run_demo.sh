#!/usr/bin/env bash
#
# Encrypted Relay Demo
# ====================
# This script demonstrates the full encrypted transaction relay flow:
#
# 1. Client submits encrypted tx to FOLLOWER node
# 2. Follower validates and forwards to SEQUENCER via HTTP
# 3. Sequencer decrypts and accepts the transaction
#
# Prerequisites:
# - Devnet running: just devnet-up
# - Python 3 with cryptography: pip install cryptography
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.."

: "${ENCLAVE:=encrypted-relay-demo}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_header() {
    echo ""
    echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  $1${NC}"
    echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
    echo ""
}

print_step() {
    echo -e "${YELLOW}▶ $1${NC}"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_info() {
    echo -e "  $1"
}

# Get RPC URLs
get_sequencer_url() {
    kurtosis port print "$ENCLAVE" op-el-2151908-node0-op-reth rpc 2>/dev/null
}

get_follower_url() {
    kurtosis port print "$ENCLAVE" op-el-2151908-node1-op-reth rpc 2>/dev/null
}

# Main demo
main() {
    print_header "Encrypted Transaction Relay Demo"

    print_step "Checking devnet status..."
    if ! kurtosis enclave inspect "$ENCLAVE" &>/dev/null; then
        echo -e "${RED}Error: Devnet not running. Start it with: just devnet-up${NC}"
        exit 1
    fi
    print_success "Devnet is running"

    # Get endpoints
    SEQUENCER_URL=$(get_sequencer_url)
    FOLLOWER_URL=$(get_follower_url)

    print_info "Sequencer (node0): $SEQUENCER_URL"
    print_info "Follower  (node1): $FOLLOWER_URL"
    echo ""

    # Step 1: Show relay parameters
    print_header "Step 1: Fetch Relay Parameters"
    print_step "Calling base_getRelayParameters on follower..."
    echo ""

    curl -s -X POST -H "Content-Type: application/json" \
        --data '{"jsonrpc":"2.0","method":"base_getRelayParameters","params":[],"id":1}' \
        "$FOLLOWER_URL" | jq '.result'

    echo ""
    print_success "Got encryption pubkey and PoW difficulty"
    echo ""

    # Step 2: Send encrypted transaction to follower
    print_header "Step 2: Send Real Encrypted Transaction"
    print_step "Creating a signed EIP-1559 transaction"
    print_step "Encrypting with sequencer's X25519 public key"
    print_step "Sending to follower at $FOLLOWER_URL"
    echo ""

    # Use virtual environment if available
    if [ -f ".venv/bin/activate" ]; then
        source .venv/bin/activate
    fi

    # Send real transaction and wait for confirmation
    python3 scripts/send_encrypted_tx.py --rpc-url "$FOLLOWER_URL" --wait --timeout 15 2>&1 | \
        grep -E "(Created|From:|To:|Value:|Nonce:|Chain ID:|Expected tx hash:|Encrypted|PoW|difficulty|time:|Response|accepted|commitment|ACCEPTED|REJECTED|Receipt|Block|Hash|Gas|Status|confirmed)"

    echo ""

    # Step 3: Show logs
    print_header "Step 3: Verify Relay Flow in Logs"

    print_step "Follower logs (forwarding):"
    echo ""
    kurtosis service logs "$ENCLAVE" op-el-2151908-node1-op-reth 2>&1 | \
        grep -i "forward" | tail -3 | \
        sed 's/\[op-el-2151908-node1-op-reth\] /  [FOLLOWER] /' | \
        sed 's/\x1b\[[0-9;]*m//g'

    echo ""
    print_step "Sequencer logs (decryption + pool submission):"
    echo ""
    kurtosis service logs "$ENCLAVE" op-el-2151908-node0-op-reth 2>&1 | \
        grep -iE "(decrypt|submitted)" | tail -4 | \
        sed 's/\[op-el-2151908-node0-op-reth\] /  [SEQUENCER] /' | \
        sed 's/\x1b\[[0-9;]*m//g'

    echo ""

    # Summary
    print_header "Demo Complete!"

    echo "The encrypted relay flow:"
    echo ""
    echo "  1. Client creates and signs an EIP-1559 transaction"
    echo "  2. Client encrypts tx with sequencer's X25519 public key"
    echo "  3. Client submits to follower's base_sendEncryptedTransaction RPC"
    echo "  4. Follower validates (encryption key, PoW, size limits)"
    echo "  5. Follower forwards to sequencer via HTTP"
    echo "  6. Sequencer decrypts with its X25519 secret key"
    echo "  7. Sequencer submits decrypted tx to transaction pool"
    echo "  8. Transaction is included in a block"
    echo ""

    echo "Key endpoints:"
    echo "  - base_getRelayParameters: Get encryption key and PoW difficulty"
    echo "  - base_sendEncryptedTransaction: Submit encrypted transaction"
    echo ""

    echo "To watch logs in real-time:"
    echo "  just relay-logs"
    echo ""
}

main "$@"
