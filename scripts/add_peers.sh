#!/usr/bin/env bash
set -euo pipefail

# Add peers between sequencer (node0) and relay (node1) in the devnet.
# This is needed for P2P forwarding since the nodes don't auto-discover each other.

SEQUENCER_RPC=$(kurtosis port print encrypted-relay-demo op-el-2151908-node0-op-reth rpc)
RELAY_RPC=$(kurtosis port print encrypted-relay-demo op-el-2151908-node1-op-reth rpc)

echo "Sequencer RPC: $SEQUENCER_RPC"
echo "Relay RPC: $RELAY_RPC"

# Get enode URLs
SEQUENCER_ENODE=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"admin_nodeInfo","params":[],"id":1}' \
  "$SEQUENCER_RPC" | jq -r '.result.enode')
RELAY_ENODE=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"admin_nodeInfo","params":[],"id":1}' \
  "$RELAY_RPC" | jq -r '.result.enode')

echo "Sequencer enode: $SEQUENCER_ENODE"
echo "Relay enode: $RELAY_ENODE"

# Add relay as peer of sequencer
echo "Adding relay to sequencer..."
curl -s -X POST -H "Content-Type: application/json" \
  --data "{\"jsonrpc\":\"2.0\",\"method\":\"admin_addPeer\",\"params\":[\"$RELAY_ENODE\"],\"id\":1}" \
  "$SEQUENCER_RPC"
echo

# Add sequencer as peer of relay
echo "Adding sequencer to relay..."
curl -s -X POST -H "Content-Type: application/json" \
  --data "{\"jsonrpc\":\"2.0\",\"method\":\"admin_addPeer\",\"params\":[\"$SEQUENCER_ENODE\"],\"id\":1}" \
  "$RELAY_RPC"
echo

# Wait for connection
sleep 3

# Check peer counts
echo "Checking sequencer peer count..."
SEQUENCER_PEERS=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"admin_peers","params":[],"id":1}' \
  "$SEQUENCER_RPC" | jq '.result | length')
echo "Sequencer has $SEQUENCER_PEERS peers"

echo "Checking relay peer count..."
RELAY_PEERS=$(curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"admin_peers","params":[],"id":1}' \
  "$RELAY_RPC" | jq '.result | length')
echo "Relay has $RELAY_PEERS peers"

if [ "$SEQUENCER_PEERS" -gt 0 ] && [ "$RELAY_PEERS" -gt 0 ]; then
  echo "Peers connected successfully!"
else
  echo "Warning: Peers may not be connected yet. Check logs."
fi
