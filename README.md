# Monterrey

A self-hosted reader for EPUB ebooks and CBZ comics:

- **`app/`**: Flutter app for iOS and Android (phone and tablet), rendering with Readium.
- **`server/`**: Go server that runs in Docker on your machine. It indexes your library,
  syncs progress and highlights, and serves the web reader.
- **`web/`**: web reader for laptops (React + Readium ts-toolkit), bundled into the server image.

The plan, milestones and user stories are in [plan.md](plan.md). The design reference is in
[design/paper-handoff](design/paper-handoff/README.md), and decisions are in [docs/adr](docs/adr/).

## Layout

```
app/       Flutter app (Paper theme in app/lib/theme, generated tokens in tokens.g.dart)
server/    Go module (cmd/monterrey, internal/…)
web/       Vite + React + TypeScript
design/    tokens.json (source of truth) + the Claude Design handoff
docker/    Dockerfile for the server image
tools/     go wrapper, token generator, font + sample-library fetchers
spikes/    throwaway M0 spike apps
docs/      ADRs and spike notes
```

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Flutter | 3.50 (stable) | Dart 3.14 |
| Node | 26 | npm |
| Docker | 29+ | builds and runs the server; also runs Go if it isn't installed |
| Go | 1.27 | optional: `tools/go` runs Go from the `golang:1.27-alpine` image when it isn't on `PATH` |
| Android SDK | API 37 platform | `flutter_readium` needs compileSdk 37 |
| Xcode | for iOS builds | macOS only |

## Common tasks

```bash
make help            # list everything
make tokens          # regenerate Dart/CSS/TS tokens after editing design/tokens.json
make sample-library  # download sample EPUBs + generate EPUB/CBZ fixtures (tools/sample-library/books)
make test            # Go, web and Flutter tests
make lint            # token check, go vet + staticcheck, tsc + oxlint, flutter analyze
make docker-build    # build the server image (monterrey:dev)
make ci-local        # run every CI job in fresh containers against a clean checkout
make app-run         # run the Flutter app on a device/emulator
```

The Flutter app currently opens on a **design-system gallery**: the Library, Book Detail and
Reading View building blocks with mockup data, in Paper and Night themes. Real screens arrive in M2.

### Notes

- **Golden tests** (`app/test/goldens`) are pixel snapshots that depend on the host's font
  rasteriser, so CI skips the `golden` tag. Re-record them locally with `make app-goldens`
  after an intended visual change, and review the PNG diff.
- **`/tmp` quota**: on machines where `/tmp` is a small per-user tmpfs, Flutter's test
  compiler fails with "Disk quota exceeded". The Makefile points `TMPDIR` at `~/.cache/monterrey-tmp`.
- **Go build tag**: `readium_nocloud` (default via `tools/go`, the Dockerfile and CI) leaves out
  go-toolkit's S3/GCS support, which cuts the binary from 62 MB to 16 MB.

## Running the server

```bash
make docker-build
docker run --rm -p 8080:8080 monterrey:dev     # http://localhost:8080
```

Library configuration, accounts and Docker Compose arrive in M1. To try the spike EPUB
reader against the sample library, see [docs/spikes/README.md](docs/spikes/README.md).

## Licences

Bundled fonts (Literata, DM Sans) are under the SIL Open Font License; see
`app/assets/fonts/*-OFL.txt`. Sample books come from Standard Ebooks (public domain) and are not committed.
