FROM golang:1.25-bookworm AS builder

RUN apt-get update && apt-get install -y --no-install-recommends \
    git make gcc g++ libc6-dev ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

ARG GOPROXY=https://goproxy.cn,https://proxy.golang.org,direct
ENV GOPROXY=${GOPROXY}

# Download Go modules first so source edits reuse the module cache layer.
COPY go.mod go.sum ./
RUN go mod download

COPY . .

ENV CGO_CFLAGS="-O -D__BLST_PORTABLE__"
ENV CGO_CFLAGS_ALLOW="-O -D__BLST_PORTABLE__"
ENV GOMAXPROCS=2

ARG GIT_COMMIT=unknown

# Verify formatting and full params + consensus/parlia test suites during build.
RUN test -z "$(gofmt -l params/config.go consensus/parlia/parlia.go consensus/parlia/snapshot.go consensus/parlia/kron_poa_test.go)"
RUN go test -p 2 ./params ./consensus/parlia

RUN go build -p 2 -ldflags "-X github.com/ethereum/go-ethereum/internal/version.gitCommit=${GIT_COMMIT}" -o /out/geth ./cmd/geth
RUN go build -p 2 -o /out/bootnode ./cmd/bootnode

FROM debian:bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -g 1000 kron \
    && useradd -u 1000 -g 1000 -m -s /sbin/nologin kron

COPY --from=builder /out/geth /usr/local/bin/geth
COPY --from=builder /out/bootnode /usr/local/bin/bootnode

ENV HOME=/tmp
USER 1000:1000

EXPOSE 8545 8546 30303 30303/udp
ENTRYPOINT ["/usr/local/bin/geth"]
