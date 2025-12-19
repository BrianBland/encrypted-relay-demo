#!/usr/bin/env bash
set -euo pipefail

: "${NODE_RETH_REPO:=git@github.com:base/node-reth.git}"
: "${NODE_RETH_BRANCH:=brianbland/encrypted-relay-poc}"
: "${NODE_RETH_IMAGE:=encrypted-relay-demo/node-reth:dev}"

# Resolve paths relative to this script's directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
NODE_RETH_DIR="$REPO_ROOT/.deps/node-reth"

# Clone or update the repository
if [ ! -d "$NODE_RETH_DIR" ]; then
  echo "Cloning $NODE_RETH_REPO into $NODE_RETH_DIR..."
  mkdir -p "$REPO_ROOT/.deps"
  git clone --branch "$NODE_RETH_BRANCH" "$NODE_RETH_REPO" "$NODE_RETH_DIR"
else
  echo "Updating $NODE_RETH_DIR..."
  git -C "$NODE_RETH_DIR" fetch origin
  git -C "$NODE_RETH_DIR" checkout "$NODE_RETH_BRANCH"
  git -C "$NODE_RETH_DIR" pull origin "$NODE_RETH_BRANCH"
fi

echo "Building $NODE_RETH_IMAGE from $NODE_RETH_DIR"
docker build -t "$NODE_RETH_IMAGE" "$NODE_RETH_DIR"

echo "Built image: $NODE_RETH_IMAGE"
