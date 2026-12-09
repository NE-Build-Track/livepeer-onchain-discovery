# Static binary on scratch, built with the Go toolchain go.mod declares (livepeer/node's own pin).
FROM --platform=$BUILDPLATFORM golang:1.27.4@sha256:6c84d962396dfb090cedb41e7ec9e9f979888641bb159a317a2bcb11c4f99bd5 AS build
ENV CGO_ENABLED=0 GOTOOLCHAIN=local GOFLAGS=-mod=readonly
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download && go mod verify
COPY . .
ARG TARGETOS
ARG TARGETARCH
RUN --mount=type=cache,target=/root/.cache/go-build \
    GOOS="$TARGETOS" GOARCH="$TARGETARCH" go build -trimpath -buildvcs=false -ldflags "-s -w" \
    -o /out/livepeer-onchain-discovery ./cmd/livepeer-onchain-discovery

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/livepeer-onchain-discovery /usr/local/bin/livepeer-onchain-discovery
COPY LICENSE /usr/share/doc/livepeer-onchain-discovery/LICENSE
USER 65532:65532
EXPOSE 8939
ENTRYPOINT ["/usr/local/bin/livepeer-onchain-discovery"]
