set dotenv-load := false

# Defaults (overridable via environment variables)
enclave := env_var_or_default('ENCLAVE', 'encrypted-relay-demo')
node_reth_image := env_var_or_default('NODE_RETH_IMAGE', 'encrypted-relay-demo/node-reth:dev')
node_reth_ref := env_var_or_default('NODE_RETH_REF', 'main')
optimism_package := env_var_or_default('OPTIMISM_PACKAGE', 'github.com/ethpandaops/optimism-package')
optimism_package_version := env_var_or_default('OPTIMISM_PACKAGE_VERSION', 'main')

# Build the docker image used by all L2 EL nodes.
build-node-reth-image:
  NODE_RETH_REF={{node_reth_ref}} NODE_RETH_IMAGE={{node_reth_image}} ./scripts/build_node_reth_image.sh

# Start the devnet.
devnet-up:
  ENCLAVE={{enclave}} OPTIMISM_PACKAGE={{optimism_package}} OPTIMISM_PACKAGE_VERSION={{optimism_package_version}} ./scripts/devnet_up.sh

# Stop and clean the devnet.
devnet-down:
  ENCLAVE={{enclave}} ./scripts/devnet_down.sh

# List services + published ports/endpoints.
devnet-info:
  ENCLAVE={{enclave}} ./scripts/devnet_info.sh

# Stream logs from multiple services with node-tag prefixes (best-effort chronological).
relay-logs *services:
  ENCLAVE={{enclave}} ./scripts/relay_logs.sh {{services}}

# Deploy EncryptedRelayConfig contract to running devnet.
deploy-contract:
  ENCLAVE={{enclave}} ./scripts/deploy_encrypted_relay_config.sh

# Run the encrypted relay demo (requires devnet to be running).
demo:
  ENCLAVE={{enclave}} ./scripts/run_demo.sh

# Send an encrypted transaction to a specific node.
send-encrypted-tx rpc_url='':
  #!/usr/bin/env bash
  if [ -z "{{rpc_url}}" ]; then
    RPC_URL=$(kurtosis port print {{enclave}} op-el-2151908-node1-op-reth rpc 2>/dev/null)
  else
    RPC_URL="{{rpc_url}}"
  fi
  python3 scripts/send_encrypted_tx.py --rpc-url "$RPC_URL"

# Hot-reload: build new image and swap it into running devnet (faster than devnet-up).
hot-reload:
  #!/usr/bin/env bash
  set -e
  echo "Building new node-reth image..."
  NODE_RETH_REF={{node_reth_ref}} NODE_RETH_IMAGE={{node_reth_image}} ./scripts/build_node_reth_image.sh
  echo "Updating sequencer (node0)..."
  kurtosis service update {{enclave}} op-el-2151908-node0-op-reth --image {{node_reth_image}}
  echo "Updating relay (node1)..."
  kurtosis service update {{enclave}} op-el-2151908-node1-op-reth --image {{node_reth_image}}
  echo "Hot-reload complete! Services restarted with new image."

# Update running devnet with new image (without rebuilding image).
swap-image:
  #!/usr/bin/env bash
  set -e
  echo "Updating sequencer (node0) with {{node_reth_image}}..."
  kurtosis service update {{enclave}} op-el-2151908-node0-op-reth --image {{node_reth_image}}
  echo "Updating relay (node1) with {{node_reth_image}}..."
  kurtosis service update {{enclave}} op-el-2151908-node1-op-reth --image {{node_reth_image}}
  echo "Swap complete! Services restarted."
