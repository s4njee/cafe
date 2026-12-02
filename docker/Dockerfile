# syntax=docker/dockerfile:1
# Monterrey server image: Go binary + built web reader, on distroless.
# Build from the repo root: docker build -f docker/Dockerfile -t monterrey .

FROM node:26-alpine AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

FROM golang:1.27-alpine AS server
WORKDIR /src
# readium_nocloud drops go-toolkit's S3/GCS support and its cloud SDKs.
ENV GOFLAGS=-tags=readium_nocloud
COPY server/go.mod ./
COPY server/go.su[m] ./
RUN go mod download
COPY server/ ./
ARG VERSION=dev
RUN CGO_ENABLED=0 go build -trimpath \
    -ldflags "-s -w -X monterrey/server/internal/httpapi.Version=${VERSION}" \
    -o /out/monterrey ./cmd/monterrey \
 && mkdir -p /out/data /out/books

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=server /out/monterrey /app/monterrey
COPY --from=web /web/dist /app/web
# Empty mount points, writable by the default user so `docker run` works without volumes.
# With Compose, ./data and your books folder are mounted over them.
COPY --from=server --chown=65532:65532 /out/data /data
COPY --from=server /out/books /books
ENV MONTERREY_LISTEN=:8080 \
    MONTERREY_WEB_DIR=/app/web \
    MONTERREY_DATA_DIR=/data
EXPOSE 8080
VOLUME ["/data"]
# Override with `user:` in compose to match the owner of your data directory (e.g. 1000:1000).
USER nonroot:nonroot
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s CMD ["/app/monterrey", "healthcheck"]
ENTRYPOINT ["/app/monterrey"]
