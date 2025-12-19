#!/usr/bin/env bash
set -euo pipefail

: "${ENCLAVE:=encrypted-relay-demo}"

if [ "$#" -lt 1 ]; then
  echo "usage: relay_logs.sh <service1> [service2 ...]" >&2
  echo "example: ENCLAVE=encrypted-relay-demo ./scripts/relay_logs.sh op-el-1 op-el-2" >&2
  exit 2
fi

# Best-effort chronological merge:
# - We run one `kurtosis service logs --follow` per service.
# - Lines are prefixed with [service] and interleaved as they arrive.
# If EL logs include timestamps, this will be 'good enough' for demos.
for svc in "$@"; do
  (
    kurtosis service logs "$ENCLAVE" "$svc" --follow 2>&1 \
      | sed -u "s/^/[$svc] /"
  ) &
done

wait