#!/usr/bin/env bash

set -euo pipefail

: "${ENCLAVE:=encrypted-relay-demo}"
: "${OPTIMISM_PACKAGE:=github.com/ethpandaops/optimism-package}"
: "${OPTIMISM_PACKAGE_VERSION:=main}"
: "${KURTOSIS_ARGS:=./devnet/kurtosis/optimism-package-args.yaml}"

# Ensure the enclave exists (idempotent).
kurtosis enclave create "$ENCLAVE" >/dev/null 2>&1 || true

echo "Starting devnet in enclave: $ENCLAVE"
echo "Package: ${OPTIMISM_PACKAGE}@${OPTIMISM_PACKAGE_VERSION}"

# NOTE:
# - Different Kurtosis versions support different flags; keep this as simple as possible.
# - If your Kurtosis installation does not support the version syntax below, adjust accordingly.
kurtosis run --enclave "$ENCLAVE" "${OPTIMISM_PACKAGE}@${OPTIMISM_PACKAGE_VERSION}" --args-file "$KURTOSIS_ARGS"

./scripts/devnet_info.sh || true

echo "Devnet started."

# Deploy EncryptedRelayConfig contract
if [ "${SKIP_CONTRACT_DEPLOY:-}" != "true" ]; then
  echo ""
  echo "Deploying EncryptedRelayConfig contract..."
  ./scripts/deploy_encrypted_relay_config.sh
else
  echo "Skipping contract deployment (SKIP_CONTRACT_DEPLOY=true)"
fi
