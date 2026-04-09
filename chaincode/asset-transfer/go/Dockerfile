FROM golang:1.20-alpine AS builder
WORKDIR /chaincode
COPY . .
RUN go mod vendor && go build -o chaincode .

FROM alpine:3.18
WORKDIR /chaincode
COPY --from=builder /chaincode/chaincode .
EXPOSE 9999
ENV CHAINCODE_SERVER_ADDRESS=0.0.0.0:9999
CMD ["./chaincode"]
