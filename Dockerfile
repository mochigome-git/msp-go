# Stage 1: Build the Go program
FROM golang:1.26.11-alpine AS builder

# Accept platform args from buildx
ARG TARGETOS
ARG TARGETARCH

# Configure Go environment for static build
ENV CGO_ENABLED=0 \
    GOOS=$TARGETOS \
    GOARCH=$TARGETARCH

WORKDIR /app

# Cache dependencies first
COPY go.mod go.sum ./
RUN go mod download

# Copy source code
COPY . .

RUN go build -trimpath -ldflags="-s -w" -o main ./cmd/

# --- Stage 2: Runtime ---
# Static binary, no shell, runs as uid 65532 (nonroot).
# Mounted certificates must be readable by that user.
FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=builder /app/main /app/main

WORKDIR /app
USER nonroot:nonroot

# Set by CI (.github/workflows/ci.yml): the release number on v* tags and
# edge-<sha> on main. Informational; the binary does not read it yet.
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION

ENTRYPOINT ["/app/main"]

# Images are built and pushed by CI, see docs/ci-cd.md:
#   push to main  -> public.ecr.aws/pixelsofts/gomsp-edge:sha-<sha>, :edge
#   push tag v*   -> :vX.Y.Z, :vX.Y, :stable, :latest
#
# Local multi-arch build:
#   docker buildx build --platform linux/amd64,linux/arm64 -t msp-go:dev .
