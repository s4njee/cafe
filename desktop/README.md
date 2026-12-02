# Monterrey Desktop

A small EPUB and comic (CBZ, CBR) reader for Linux, then macOS and Windows: the web reader
(`web/`) in the system webview, with a Rust core that reads books from your disk. See
[plan.md](plan.md) for goals and milestones, and [ADR 0005](../docs/adr/0005-desktop-toolkit.md)
for why it's Tauri.

**Size budget: 20 MB** for the binary and every installer bundle (`make desktop-size`).
The first D1 build is 7.7 MB (binary) and 5.0 MB (`.deb`, `.rpm`).

## Layout

| Folder | What it is |
|---|---|
| `core/` | `monterrey-core`: the library (EPUB, CBZ, CBR), local state, and the local API |
| `app/` | `monterrey-desktop`: the Tauri shell (window, `monterrey://` protocol, dialogs, drag and drop) |
| `tools/size-check.sh` | Fails if the binary or a bundle is over budget |
| `spike/` | The D0 prototypes (Tauri and gpui), kept for reference |

The web app runs **unchanged**. The core answers the same `/api/...` requests as the Go server,
with the same response shapes (`server/internal/httpapi`), over `monterrey://localhost`. The few
desktop differences in `web/` are in `src/platform.ts` and `src/components/DesktopActions.tsx`.
Desktop-only endpoints are under `/api/local/`:

| Endpoint | Does |
|---|---|
| `POST /api/local/pick-files` | Native Open dialog; adds and returns `{ids, failed}` (app) |
| `POST /api/local/pick-folder` | Native folder dialog; adds the folder and scans it (app) |
| `GET /api/local` | Library folders and counts |
| `POST /api/local/files` `{paths}` | Adds files by path |
| `POST /api/local/folders` `{path}` | Adds a folder and scans it |
| `DELETE /api/local/folders?path=` | Removes a folder's books from the library (state is kept) |
| `POST /api/local/rescan` | Rescans every folder |

Data lives in the app data folder (`~/.local/share/dev.monterrey.desktop/` on Linux):
`library.json`, `state.json` and `covers/`. Extracted CBR pages and scaled comic pages are in the
cache folder (`~/.cache/dev.monterrey.desktop/`).

## Build and run

Needs Rust (stable), Node (for `web/`), and WebKitGTK 4.1 on Linux (`webkit2gtk-4.1` on Arch).

```bash
make desktop-run ARGS=path/to/book.epub
```

```bash
make desktop-test
```

```bash
make desktop-bundle
```

```bash
make desktop-size
```

`make desktop-run` builds `web/dist` first, because the app embeds it at compile time. With no
arguments it opens the library. Files and folders on the command line are added and the first
book opens.

### Checking the app by hand, scripted

Debug builds run the JavaScript file named by `MONTERREY_DEV_SCRIPT` in the page, and accept
`POST /api/local/dev-log` (printed to the terminal). Point `XDG_DATA_HOME` and `XDG_CACHE_HOME`
at a scratch folder to keep your own library out of it:

```bash
XDG_DATA_HOME=/tmp/m/data XDG_CACHE_HOME=/tmp/m/cache MONTERREY_DEV_SCRIPT=turn.js cargo run -p monterrey-desktop -- book.epub
```
