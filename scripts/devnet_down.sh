#!/usr/bin/env bash
set -euo pipefail

: "${ENCLAVE:=encrypted-relay-demo}"

echo "Stopping enclave: $ENCLAVE"

# Best-effort cleanup.
kurtosis enclave stop "$ENCLAVE" || true
kurtosis enclave rm -f "$ENCLAVE" || true

echo "Enclave removed."