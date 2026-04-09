# Hyperledger Fabric DevOps Network

A production-ready Hyperledger Fabric v2.5.4 deployment featuring automated CI/CD pipelines and observability.

## 🚀 Architecture Highlights
- **Fabric Network:** 1 Org, 2 Peers (CouchDB), 1 Raft Orderer.
- **Security:** Fully integrated Fabric CA and TLS encryption.
- **Chaincode:** Go-based asset-transfer deployed via automated lifecycle scripts.
- **Observability:** Prometheus & Grafana stack for real-time peer metrics.
- **Automation:** Jenkins CI/CD pipeline for automated validation.

## 🛠 Project Structure
- `/scripts`: Automation for setup, health-checks, and deployment.
- `/chaincode`: Smart contract source code.
- `/config`: Fabric configuration (configtx, core, orderer).
- `/monitoring`: Prometheus and Grafana configurations.
- `Jenkinsfile`: Pipeline definition.

## ⚙️ How to Run
1. **Setup:** `bash scripts/setup.sh`
2. **Deploy Chaincode:** `bash scripts/deploy-chaincode.sh`
3. **Check Health:** `bash scripts/health-check.sh`
4. **Cleanup:** `bash scripts/cleanup.sh`

## 📝 Runtime Notes
Validated on Ubuntu 22.04 (VirtualBox). Network logic specifically handles Docker socket permissions and specific network bridge modes encountered in virtualized environments.
