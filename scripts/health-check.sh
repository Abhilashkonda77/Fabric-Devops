#!/bin/bash
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'

echo ""
echo -e "${GREEN}=== Container Status ===${NC}"
for pat in orderer peer0 peer1 couchdb0 couchdb1 chaincode.basic cli; do
  name=$(docker ps --filter "name=${pat}" --filter "status=running" --format "{{.Names}}" | head -1)
  if [ -n "$name" ]; then
    status=$(docker inspect --format='{{.State.Status}}' "$name" 2>/dev/null)
    echo -e "  ${GREEN}✓${NC} ${name}: ${status}"
  else
    echo -e "  ${RED}✗${NC} ${pat}: NOT RUNNING"
  fi
done

echo ""
echo -e "${GREEN}=== CouchDB Health ===${NC}"
curl -sf http://admin:adminpw@localhost:5984/_up 2>/dev/null && echo "  ✓ couchdb0 healthy" || echo -e "  ${RED}✗ couchdb0 unreachable${NC}"
curl -sf http://admin:adminpw@localhost:6984/_up 2>/dev/null && echo "  ✓ couchdb1 healthy" || echo -e "  ${RED}✗ couchdb1 unreachable${NC}"

echo ""
echo -e "${GREEN}=== Channel & Chaincode ===${NC}"
CLI=$(docker ps --filter "name=cli" --filter "status=running" --format "{{.Names}}" | head -1)
if [ -n "$CLI" ]; then
  docker exec "$CLI" peer channel list 2>/dev/null || echo "  Channel list unavailable"
  echo ""
  docker exec "$CLI" peer lifecycle chaincode querycommitted --channelID mychannel 2>/dev/null || echo "  No chaincode committed"
fi

echo ""
echo -e "${GREEN}=== Recent Logs — Orderer ===${NC}"
ORDERER=$(docker ps --filter "name=orderer" --filter "status=running" --format "{{.Names}}" | head -1)
[ -n "$ORDERER" ] && docker logs --tail 6 "$ORDERER" 2>&1

echo ""
echo -e "${GREEN}=== Recent Logs — Peer0 ===${NC}"
PEER0=$(docker ps --filter "name=peer0" --filter "status=running" --format "{{.Names}}" | head -1)
[ -n "$PEER0" ] && docker logs --tail 6 "$PEER0" 2>&1
