# Build from core/: docker build -f cmd/labrador-server/Dockerfile .
# The build stage runs on the builder's own CPU and cross-compiles, so
# the arm64 image doesn't compile Go under (slow) emulation.
# mirror.gcr.io: Docker Hub's official images without its rate limits.
FROM --platform=$BUILDPLATFORM mirror.gcr.io/library/golang:1.27-alpine AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ARG VERSION=dev
RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} go build -trimpath -tags ts_omit_logtail \
      -ldflags="-s -w -X github.com/soloa715/labrador/core/server.Version=${VERSION}" \
      -o /labrador-server ./cmd/labrador-server
# A new named volume starts as a copy of the image's /data, owner included,
# so the nonroot user (65532) can write to it on first start.
RUN mkdir -p /data && chmod 700 /data

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /labrador-server /labrador-server
COPY --from=build --chown=65532:65532 /data /data
ENV LABRADOR_DATA=/data LABRADOR_LISTEN=:8470
VOLUME /data
EXPOSE 8470
USER nonroot
ENTRYPOINT ["/labrador-server"]
