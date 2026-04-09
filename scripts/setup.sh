#!/bin/bash
# =============================================================================
# Hyperledger Fabric Network — Full Setup Script v5
# Uses Chaincode-as-a-Service (CCaaS) to bypass Docker socket issues on VirtualBox
# =============================================================================
set -e

export FABRIC_VERSION=2.5.4
export CA_VERSION=1.5.7
export CHANNEL_NAME="mychannel"
export CC_NAME="basic"
export CC_VERSION="1.0"
export CC_SEQUENCE=1
export COMPOSE_PROJECT_NAME="fabricnet"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC}  $1"; }
step()    { echo -e "${BLUE}[STEP]${NC}  $1"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $1"; }
error()   { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

export FABRIC_CFG_PATH="${PROJECT_DIR}/config"
export PATH="${PROJECT_DIR}/bin:${PATH}"

# TLS path shortcuts inside CLI container
CRYPTO_BASE="/opt/gopath/src/github.com/hyperledger/fabric/peer/crypto"
ORDERER_CA="${CRYPTO_BASE}/ordererOrganizations/example.com/orderers/orderer.example.com/tls/ca.crt"
PEER0_TLS="${CRYPTO_BASE}/peerOrganizations/org1.example.com/peers/peer0.org1.example.com/tls/ca.crt"
PEER1_TLS="${CRYPTO_BASE}/peerOrganizations/org1.example.com/peers/peer1.org1.example.com/tls/ca.crt"
PEER1_CERT="${CRYPTO_BASE}/peerOrganizations/org1.example.com/peers/peer1.org1.example.com/tls/server.crt"
PEER1_KEY="${CRYPTO_BASE}/peerOrganizations/org1.example.com/peers/peer1.org1.example.com/tls/server.key"

get_cli() {
  docker ps --filter "name=cli" --filter "status=running" --format "{{.Names}}" | head -1
}

# ─── Step 1: Prerequisites ────────────────────────────────────────────────────
check_prereqs() {
  step "Checking prerequisites..."
  for cmd in docker docker-compose curl go; do
    command -v $cmd &>/dev/null || error "$cmd not found. Please install it."
  done
  docker info &>/dev/null || error "Docker not running. Run: sudo systemctl start docker"
  groups | grep -q docker || warn "Not in docker group. If you see permission errors: sudo usermod -aG docker \$USER && newgrp docker"
  info "Prerequisites OK."
}

# ─── Step 2: Download Fabric binaries ────────────────────────────────────────
install_fabric_binaries() {
  if [ -d "${PROJECT_DIR}/bin" ] && [ -f "${PROJECT_DIR}/bin/cryptogen" ]; then
    info "Fabric binaries already present."
    return
  fi
  step "Downloading Fabric ${FABRIC_VERSION} binaries..."
  curl -sSL https://raw.githubusercontent.com/hyperledger/fabric/main/scripts/install-fabric.sh \
    | bash -s -- --fabric-version ${FABRIC_VERSION} --ca-version ${CA_VERSION} binary
  info "Binaries downloaded."
}

# ─── Step 3: Crypto material ──────────────────────────────────────────────────
generate_crypto() {
  step "Generating cryptographic material (cryptogen)..."
  rm -rf "${PROJECT_DIR}/crypto-config"
  "${PROJECT_DIR}/bin/cryptogen" generate \
    --config="${PROJECT_DIR}/config/crypto-config.yaml" \
    --output="${PROJECT_DIR}/crypto-config"
  info "Crypto material generated at ./crypto-config/"
}

# ─── Step 4: Channel artifacts ───────────────────────────────────────────────
generate_channel_artifacts() {
  step "Generating genesis block and channel transaction..."
  mkdir -p "${PROJECT_DIR}/channel-artifacts"

  "${PROJECT_DIR}/bin/configtxgen" \
    -profile TwoOrgsOrdererGenesis \
    -channelID system-channel \
    -outputBlock "${PROJECT_DIR}/channel-artifacts/genesis.block" \
    -configPath "${PROJECT_DIR}/config"
  info "Genesis block created."

  "${PROJECT_DIR}/bin/configtxgen" \
    -profile TwoOrgsChannel \
    -outputCreateChannelTx "${PROJECT_DIR}/channel-artifacts/${CHANNEL_NAME}.tx" \
    -channelID ${CHANNEL_NAME} \
    -configPath "${PROJECT_DIR}/config"
  info "Channel tx created."

  "${PROJECT_DIR}/bin/configtxgen" \
    -profile TwoOrgsChannel \
    -outputAnchorPeersUpdate "${PROJECT_DIR}/channel-artifacts/Org1MSPanchors.tx" \
    -channelID ${CHANNEL_NAME} \
    -asOrg Org1MSP \
    -configPath "${PROJECT_DIR}/config"
  info "Anchor peer tx created."
}

# ─── Step 5: Build & start all containers ────────────────────────────────────
start_network() {
  step "Building chaincode image (local Docker build — not inside peer)..."
  # This build happens on the HOST Docker daemon, not through peer socket
  # So VirtualBox socket issues do NOT affect this step
  docker build -t basic-chaincode:latest \
    -f "${PROJECT_DIR}/chaincode/asset-transfer/go/Dockerfile" \
    "${PROJECT_DIR}/chaincode/asset-transfer/go/"
  info "Chaincode image built: basic-chaincode:latest"

  step "Starting all Docker containers (project: ${COMPOSE_PROJECT_NAME})..."
  IMAGE_TAG=${FABRIC_VERSION} docker-compose -p ${COMPOSE_PROJECT_NAME} up -d

  info "Waiting 35s for containers to stabilize..."
  sleep 35

  info "Container status:"
  for svc in orderer peer0 peer1 couchdb0 couchdb1 chaincode cli; do
    name=$(docker ps --filter "name=${svc}" --filter "status=running" --format "{{.Names}}" | head -1)
    if [ -n "$name" ]; then
      info "  ✓ ${name}"
    else
      error "  ✗ ${svc} not running. Check: docker logs <container_name>"
    fi
  done
}

# ─── Step 6: Create channel and join peers ───────────────────────────────────
setup_channel() {
  local CLI=$(get_cli)
  step "Creating channel '${CHANNEL_NAME}'..."

  docker exec "$CLI" peer channel create \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    -c ${CHANNEL_NAME} \
    -f /opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/${CHANNEL_NAME}.tx \
    --outputBlock /opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/${CHANNEL_NAME}.block \
    --tls --cafile ${ORDERER_CA}
  info "Channel created."

  step "Joining peer0 to channel..."
  docker exec "$CLI" peer channel join \
    -b /opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/${CHANNEL_NAME}.block
  info "peer0 joined."

  step "Joining peer1 to channel..."
  docker exec \
    -e CORE_PEER_ADDRESS=peer1.org1.example.com:8051 \
    -e CORE_PEER_TLS_CERT_FILE=${PEER1_CERT} \
    -e CORE_PEER_TLS_KEY_FILE=${PEER1_KEY} \
    -e CORE_PEER_TLS_ROOTCERT_FILE=${PEER1_TLS} \
    "$CLI" peer channel join \
    -b /opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/${CHANNEL_NAME}.block
  info "peer1 joined."

  step "Updating anchor peer..."
  docker exec "$CLI" peer channel update \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    -c ${CHANNEL_NAME} \
    -f /opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/Org1MSPanchors.tx \
    --tls --cafile ${ORDERER_CA}
  info "Anchor peer updated."
}

# ─── Step 7: Package chaincode (host binary) ─────────────────────────────────
package_chaincode() {
  step "Vendoring Go modules..."
  cd "${PROJECT_DIR}/chaincode/asset-transfer/go"
  go mod tidy 2>/dev/null || true
  go mod vendor
  cd "${PROJECT_DIR}"

  step "Packaging chaincode using host peer binary..."
  "${PROJECT_DIR}/bin/peer" lifecycle chaincode package \
    "${PROJECT_DIR}/channel-artifacts/${CC_NAME}.tar.gz" \
    --path "${PROJECT_DIR}/chaincode/asset-transfer/go" \
    --lang golang \
    --label ${CC_NAME}_${CC_VERSION}

  ls -lh "${PROJECT_DIR}/channel-artifacts/${CC_NAME}.tar.gz"
  info "Chaincode packaged."
}

# ─── Step 8: Install, approve, commit chaincode ──────────────────────────────
deploy_chaincode() {
  local CLI=$(get_cli)
  local CC_PKG="/opt/gopath/src/github.com/hyperledger/fabric/peer/channel-artifacts/${CC_NAME}.tar.gz"

  step "Installing chaincode on peer0..."
  docker exec "$CLI" peer lifecycle chaincode install ${CC_PKG}

  step "Installing chaincode on peer1..."
  docker exec \
    -e CORE_PEER_ADDRESS=peer1.org1.example.com:8051 \
    -e CORE_PEER_TLS_CERT_FILE=${PEER1_CERT} \
    -e CORE_PEER_TLS_KEY_FILE=${PEER1_KEY} \
    -e CORE_PEER_TLS_ROOTCERT_FILE=${PEER1_TLS} \
    "$CLI" peer lifecycle chaincode install ${CC_PKG}

  sleep 3
  step "Getting package ID..."
  PACKAGE_ID=$(docker exec "$CLI" peer lifecycle chaincode queryinstalled 2>&1 \
    | grep "${CC_NAME}_${CC_VERSION}" \
    | awk -F 'Package ID: ' '{print $2}' \
    | awk '{print $1}' \
    | tr -d ',')
  [ -z "$PACKAGE_ID" ] && error "Package ID not found. Check peer install logs."
  info "Package ID: ${PACKAGE_ID}"

  # Write the package ID to a file for reference
  echo "${PACKAGE_ID}" > "${PROJECT_DIR}/channel-artifacts/package-id.txt"

  step "Approving chaincode definition for Org1..."
  docker exec "$CLI" peer lifecycle chaincode approveformyorg \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    --tls --cafile ${ORDERER_CA} \
    --channelID ${CHANNEL_NAME} \
    --name ${CC_NAME} \
    --version ${CC_VERSION} \
    --package-id ${PACKAGE_ID} \
    --sequence ${CC_SEQUENCE}

  step "Checking commit readiness..."
  docker exec "$CLI" peer lifecycle chaincode checkcommitreadiness \
    --channelID ${CHANNEL_NAME} \
    --name ${CC_NAME} \
    --version ${CC_VERSION} \
    --sequence ${CC_SEQUENCE} \
    --output json
  info "Commit readiness: Org1 approved."

  step "Committing chaincode to channel..."
  docker exec "$CLI" peer lifecycle chaincode commit \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    --tls --cafile ${ORDERER_CA} \
    --channelID ${CHANNEL_NAME} \
    --name ${CC_NAME} \
    --version ${CC_VERSION} \
    --sequence ${CC_SEQUENCE} \
    --peerAddresses peer0.org1.example.com:7051 \
    --tlsRootCertFiles ${PEER0_TLS}

  step "Verifying committed chaincode..."
  docker exec "$CLI" peer lifecycle chaincode querycommitted \
    --channelID ${CHANNEL_NAME} --name ${CC_NAME}
  info "Chaincode committed successfully."
}

# ─── Step 9: Test invoke and query ───────────────────────────────────────────
test_transactions() {
  local CLI=$(get_cli)
  step "=== Transaction Tests ==="

  step "1/4 — InitLedger (populates 6 assets)..."
  docker exec "$CLI" peer chaincode invoke \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    --tls --cafile ${ORDERER_CA} \
    -C ${CHANNEL_NAME} -n ${CC_NAME} \
    --peerAddresses peer0.org1.example.com:7051 \
    --tlsRootCertFiles ${PEER0_TLS} \
    -c '{"function":"InitLedger","Args":[]}'
  sleep 5

  step "2/4 — GetAllAssets (query)..."
  docker exec "$CLI" peer chaincode query \
    -C ${CHANNEL_NAME} -n ${CC_NAME} \
    -c '{"function":"GetAllAssets","Args":[]}'

  step "3/4 — CreateAsset asset100 (invoke)..."
  docker exec "$CLI" peer chaincode invoke \
    -o orderer.example.com:7050 \
    --ordererTLSHostnameOverride orderer.example.com \
    --tls --cafile ${ORDERER_CA} \
    -C ${CHANNEL_NAME} -n ${CC_NAME} \
    --peerAddresses peer0.org1.example.com:7051 \
    --tlsRootCertFiles ${PEER0_TLS} \
    -c '{"function":"CreateAsset","Args":["asset100","blue","10","Alice","500"]}'
  sleep 3

  step "4/4 — ReadAsset asset100 (query)..."
  docker exec "$CLI" peer chaincode query \
    -C ${CHANNEL_NAME} -n ${CC_NAME} \
    -c '{"function":"ReadAsset","Args":["asset100"]}'

  info ""
  info "All transaction tests PASSED!"
}

# ─── Main ─────────────────────────────────────────────────────────────────────
main() {
  echo ""
  echo -e "${BLUE}╔══════════════════════════════════════════════════════╗${NC}"
  echo -e "${BLUE}║   Hyperledger Fabric Network Setup — v5 (CCaaS)      ║${NC}"
  echo -e "${BLUE}╚══════════════════════════════════════════════════════╝${NC}"
  info "Project dir    : ${PROJECT_DIR}"
  info "Compose project: ${COMPOSE_PROJECT_NAME}"
  info "Fabric version : ${FABRIC_VERSION}"
  echo ""

  check_prereqs
  install_fabric_binaries
  generate_crypto
  generate_channel_artifacts
  start_network
  setup_channel
  package_chaincode
  deploy_chaincode
  test_transactions

  echo ""
  echo -e "${GREEN}╔══════════════════════════════════════════════════════╗${NC}"
  echo -e "${GREEN}║   NETWORK FULLY OPERATIONAL                          ║${NC}"
  echo -e "${GREEN}╠══════════════════════════════════════════════════════╣${NC}"
  echo -e "${GREEN}║  Channel  : mychannel                                ║${NC}"
  echo -e "${GREEN}║  Chaincode: basic v1.0 (CCaaS mode)                  ║${NC}"
  echo -e "${GREEN}║  CouchDB0 : http://localhost:5984/_utils              ║${NC}"
  echo -e "${GREEN}║  CouchDB1 : http://localhost:6984/_utils              ║${NC}"
  echo -e "${GREEN}╠══════════════════════════════════════════════════════╣${NC}"
  echo -e "${GREEN}║  Health check : bash scripts/health-check.sh         ║${NC}"
  echo -e "${GREEN}║  Teardown     : bash scripts/cleanup.sh              ║${NC}"
  echo -e "${GREEN}╚══════════════════════════════════════════════════════╝${NC}"
}

main "$@"
