pipeline {
    agent any

    environment {
        FABRIC_VERSION  = '2.5.4'
        CHANNEL_NAME    = 'mychannel'
        CC_NAME         = 'basic'
        CC_VERSION      = '1.0'
        COMPOSE_PROJECT = 'fabricnet'
    }

    stages {

        stage('Checkout') {
            steps { checkout scm }
        }

        stage('Validate Tools') {
            steps {
                sh '''
                    docker --version
                    docker-compose --version
                    go version
                    echo "Tool check complete"
                '''
            }
        }

        stage('Lint & Build Chaincode') {
            steps {
                dir('chaincode/asset-transfer/go') {
                    sh '''
                        go mod tidy
                        go mod vendor
                        go vet ./...
                        go build ./...
                        echo "Chaincode build OK"
                    '''
                }
            }
        }

        stage('Build Chaincode Image') {
            steps {
                sh '''
                    docker build -t basic-chaincode:latest \
                        -f chaincode/asset-transfer/go/Dockerfile \
                        chaincode/asset-transfer/go/
                '''
            }
        }

        stage('Generate Crypto & Artifacts') {
            steps {
                sh '''
                    export PATH="$PWD/bin:$PATH"
                    export FABRIC_CFG_PATH="$PWD/config"
                    [ -f bin/cryptogen ] || bash scripts/setup.sh install_fabric_binaries
                    rm -rf crypto-config channel-artifacts
                    bin/cryptogen generate --config=config/crypto-config.yaml --output=crypto-config
                    mkdir -p channel-artifacts
                    bin/configtxgen -profile TwoOrgsOrdererGenesis -channelID system-channel \
                        -outputBlock channel-artifacts/genesis.block -configPath config
                    bin/configtxgen -profile TwoOrgsChannel \
                        -outputCreateChannelTx channel-artifacts/mychannel.tx \
                        -channelID mychannel -configPath config
                    bin/configtxgen -profile TwoOrgsChannel \
                        -outputAnchorPeersUpdate channel-artifacts/Org1MSPanchors.tx \
                        -channelID mychannel -asOrg Org1MSP -configPath config
                '''
            }
        }

        stage('Start Network') {
            steps {
                sh '''
                    IMAGE_TAG=${FABRIC_VERSION} docker-compose -p ${COMPOSE_PROJECT} up -d
                    sleep 35
                    docker ps | grep -E "(orderer|peer|couch|chaincode|cli)"
                '''
            }
        }

        stage('Setup Channel') {
            steps {
                sh 'bash scripts/setup.sh setup_channel 2>&1 || true'
            }
        }

        stage('Deploy Chaincode') {
            steps {
                sh 'bash scripts/setup.sh package_chaincode && bash scripts/setup.sh deploy_chaincode'
            }
        }

        stage('Integration Tests') {
            steps {
                sh '''
                    CLI=$(docker ps --filter "name=cli" --format "{{.Names}}" | head -1)
                    ORDERER_CA="/opt/gopath/src/github.com/hyperledger/fabric/peer/crypto/ordererOrganizations/example.com/orderers/orderer.example.com/tls/ca.crt"
                    PEER0_TLS="/opt/gopath/src/github.com/hyperledger/fabric/peer/crypto/peerOrganizations/org1.example.com/peers/peer0.org1.example.com/tls/ca.crt"

                    docker exec "$CLI" peer chaincode invoke \
                        -o orderer.example.com:7050 --ordererTLSHostnameOverride orderer.example.com \
                        --tls --cafile $ORDERER_CA \
                        -C mychannel -n basic \
                        --peerAddresses peer0.org1.example.com:7051 --tlsRootCertFiles $PEER0_TLS \
                        -c '"'"'{"function":"InitLedger","Args":[]}'"'"'
                    sleep 5

                    RESULT=$(docker exec "$CLI" peer chaincode query -C mychannel -n basic \
                        -c '"'"'{"function":"GetAllAssets","Args":[]}'"'"')
                    echo "Query result: $RESULT"
                    echo "$RESULT" | grep -q "asset1" || (echo "TEST FAILED" && exit 1)
                    echo "Integration tests PASSED"
                '''
            }
        }

        stage('Health Check') {
            steps { sh 'bash scripts/health-check.sh' }
        }
    }

    post {
        always {
            sh '''
                docker logs fabricnet_orderer.example.com_1 --tail 30 2>&1 > orderer.log || true
                docker logs fabricnet_peer0.org1.example.com_1 --tail 30 2>&1 > peer0.log || true
                docker logs fabricnet_peer1.org1.example.com_1 --tail 30 2>&1 > peer1.log || true
            '''
            archiveArtifacts artifacts: '*.log', allowEmptyArchive: true
        }
        failure  { sh 'docker-compose -p fabricnet logs --tail=20 || true' }
        cleanup  { sh 'bash scripts/cleanup.sh || true' }
    }
}
