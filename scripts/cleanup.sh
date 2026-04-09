#!/bin/bash
set -e
GREEN='\033[0;32m'; NC='\033[0m'
info() { echo -e "${GREEN}[INFO]${NC}  $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

info "Stopping network (project: fabricnet)..."
docker-compose -p fabricnet down --volumes --remove-orphans 2>/dev/null || \
  docker-compose down --volumes --remove-orphans 2>/dev/null || true

info "Removing dev-peer chaincode containers..."
docker ps -a --filter "name=dev-peer" --format "{{.ID}}" | xargs -r docker rm -f 2>/dev/null || true
docker images --filter "reference=dev-peer*" --format "{{.ID}}" | xargs -r docker rmi -f 2>/dev/null || true
docker images --filter "reference=basic-chaincode*" --format "{{.ID}}" | xargs -r docker rmi -f 2>/dev/null || true

info "Removing generated artifacts..."
rm -rf crypto-config channel-artifacts

info "Pruning Docker volumes..."
docker volume prune -f

info "Done. Network is fully torn down."
