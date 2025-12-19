#!/usr/bin/env bash
set -euo pipefail

: "${ENCLAVE:=encrypted-relay-demo}"

echo "=== Enclave: $ENCLAVE ==="

# These commands vary slightly across Kurtosis versions; keep them best-effort.
(kurtosis enclave inspect "$ENCLAVE" || true)

echo ""
echo "=== Services ==="
(kurtosis enclave inspect "$ENCLAVE" 2>/dev/null | sed -n '1,200p' || true)
