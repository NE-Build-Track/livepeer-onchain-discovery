# Static binary on scratch, built with the Go toolchain go.mod declares (livepeer/node's own pin).
FROM --platform=$BUILDPLATFORM golang:1.27.5@sha256:69a66737734b5ce5a8fd0d5f4a6f2cfa052d4c5771d9617947b0603680551deb AS build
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
