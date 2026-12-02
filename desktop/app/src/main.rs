//! Monterrey Desktop: the web reader (`web/`, embedded at build time) in the
//! system webview, served with the local API over the `monterrey://` scheme.
//! No localhost port is opened.
//!
//!   monterrey [book.epub | comic.cbz | comic.cbr | folder]…
//!
//! Files given on the command line or dropped on the window are added to the
//! library and opened; folders become library folders.
//!
//! A Monterrey server can be signed in to from the Server page (D2); its device
//! token is kept in the OS keychain (`keychain.rs`) and synced in the background.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod keychain;

use std::path::PathBuf;
use std::sync::{Arc, mpsc};
use std::time::Duration;

use monterrey_core::{Core, Request, Response, Store};
use serde_json::{Value, json};
use tauri::http;
use tauri::{AppHandle, DragDropEvent, Manager, RunEvent, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_dialog::DialogExt;

/// Tells the web app it's running in the desktop shell (see web/src/platform.ts).
const INIT_SCRIPT: &str = "window.__MONTERREY_DESKTOP__ = { version: 1 };";

fn main() {
    let args: Vec<PathBuf> = std::env::args_os().skip(1).map(PathBuf::from).collect();

    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .register_asynchronous_uri_scheme_protocol("monterrey", |ctx, request, responder| {
            let app = ctx.app_handle().clone();
            // Book files and dialogs can take a while: never block the UI thread.
            std::thread::spawn(move || responder.respond(serve(&app, &request)));
        })
        .setup(move |app| {
            let data = app.path().app_data_dir()?;
            let cache = app.path().app_cache_dir()?;
            let core = Arc::new(Core::with_secrets(Store::open(data, cache), Box::new(keychain::Keychain::open())));
            app.manage(core.clone());
            let handle = app.handle().clone();
            core.server.set_notify(Box::new(move || {
                if let Some(w) = handle.get_webview_window("main") {
                    let _ = w.eval("window.dispatchEvent(new Event('monterrey:library-changed'))");
                }
            }));
            core.start_sync();

            let (ids, failed) = core.add_paths(&args);
            for (path, error) in &failed {
                eprintln!("monterrey: {}: {error}", path.display());
            }
            let start = ids.first().map(|id| format!("/read/{id}")).unwrap_or_else(|| "/".into());
            WebviewWindowBuilder::new(
                app,
                "main",
                WebviewUrl::CustomProtocol(format!("monterrey://localhost{start}").parse()?),
            )
            .title("Monterrey")
            .inner_size(1200.0, 860.0)
            .min_inner_size(420.0, 360.0)
            .background_color(tauri::window::Color(0xF5, 0xEE, 0xE1, 0xFF))
            .initialization_script(init_script())
            .build()?;
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::DragDrop(DragDropEvent::Drop { paths, .. }) = event {
                let app = window.app_handle().clone();
                let paths = paths.clone();
                std::thread::spawn(move || {
                    let core = app.state::<Arc<Core>>();
                    let (ids, failed) = core.add_paths(&paths);
                    announce(&app, &ids, &failed);
                });
            }
        })
        .build(tauri::generate_context!())
        .expect("Monterrey couldn't start")
        .run(|app, event| {
            if let RunEvent::Exit = event {
                flush(app);
            }
        });
}

/// Sends the last reading position before quitting, waiting at most two seconds.
fn flush(app: &AppHandle) {
    let core = app.state::<Arc<Core>>().inner().clone();
    if core.server.client().is_none() {
        return;
    }
    let (done, wait) = mpsc::channel();
    std::thread::spawn(move || {
        let _ = core.sync_now(true);
        let _ = done.send(());
    });
    let _ = wait.recv_timeout(Duration::from_secs(2));
}

/// The page's start-up script. Debug builds also run `$MONTERREY_DEV_SCRIPT`
/// (a JavaScript file), which the desktop checks use to drive the reader.
fn init_script() -> String {
    let mut script = INIT_SCRIPT.to_string();
    if cfg!(debug_assertions)
        && let Some(extra) = std::env::var_os("MONTERREY_DEV_SCRIPT").and_then(|p| std::fs::read_to_string(p).ok())
    {
        script.push_str("\nif (window.top === window) {\n");
        script.push_str(&extra);
        script.push_str("\n}");
    }
    script
}

/// Tells the page what was just added (it opens the first book or shows the problems).
fn announce(app: &AppHandle, ids: &[String], failed: &[(PathBuf, String)]) {
    let detail = opened_json(ids, failed);
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.eval(format!("window.dispatchEvent(new CustomEvent('monterrey:opened', {{ detail: {detail} }}))"));
    }
}

fn opened_json(ids: &[String], failed: &[(PathBuf, String)]) -> Value {
    let failed: Vec<Value> = failed
        .iter()
        .map(|(p, e)| json!({"path": p, "name": p.file_name().map(|n| n.to_string_lossy().into_owned()), "error": e}))
        .collect();
    json!({"ids": ids, "failed": failed})
}

fn serve(app: &AppHandle, request: &http::Request<Vec<u8>>) -> http::Response<Vec<u8>> {
    let uri = request.uri();
    let path = uri.path();
    let method = request.method().as_str();
    let response = if path.starts_with("/api/") {
        let core = app.state::<Arc<Core>>();
        match (method, path) {
            ("POST", "/api/local/pick-files") => pick_files(app, &core),
            ("POST", "/api/local/pick-folder") => pick_folder(app, &core),
            // Debug builds: lets MONTERREY_DEV_SCRIPT report back to the terminal.
            ("POST", "/api/local/dev-log") if cfg!(debug_assertions) => {
                eprintln!("[page] {}", String::from_utf8_lossy(request.body()));
                Response::no_content()
            }
            _ => core.handle(&Request { method, path, query: uri.query().unwrap_or(""), body: request.body() }),
        }
    } else {
        asset(app, path)
    };
    let mut builder = http::Response::builder()
        .status(response.status)
        .header("Content-Type", &response.mime)
        .header("Cache-Control", response.cache.unwrap_or("no-cache"));
    if response.mime.starts_with("text/html") {
        // The reader's pages are trusted (ours and the book's); keep them off the network.
        builder = builder.header("Referrer-Policy", "no-referrer");
    }
    builder.body(response.body).unwrap_or_else(|_| http::Response::new(Vec::new()))
}

/// The embedded web app, with the single-page-app fallback to index.html.
fn asset(app: &AppHandle, path: &str) -> Response {
    let resolver = app.asset_resolver();
    let rel = path.trim_start_matches('/');
    let found = (!rel.is_empty()).then(|| resolver.get(rel.to_string())).flatten();
    match found.or_else(|| resolver.get("index.html".into())) {
        Some(a) => {
            let mut r = Response::bytes(&a.mime_type, a.bytes);
            // Hashed build files never change; fonts rarely.
            if rel.starts_with("assets/") || rel.starts_with("fonts/") {
                r.cache = Some("max-age=31536000, immutable");
            }
            r
        }
        None => Response::error(404, "not found"),
    }
}

fn pick_files(app: &AppHandle, core: &Core) -> Response {
    let picked = app
        .dialog()
        .file()
        .set_title("Open books")
        .add_filter("Books and comics", &["epub", "cbz", "cbr"])
        .blocking_pick_files();
    let paths: Vec<PathBuf> = picked.unwrap_or_default().into_iter().filter_map(|p| p.into_path().ok()).collect();
    let (ids, failed) = core.add_paths(&paths);
    Response::json(&opened_json(&ids, &failed))
}

fn pick_folder(app: &AppHandle, core: &Core) -> Response {
    let Some(folder) = app.dialog().file().set_title("Add a folder to your library").blocking_pick_folder() else {
        return Response::json(&json!({"cancelled": true}));
    };
    let Ok(path) = folder.into_path() else { return Response::error(400, "that folder can't be used") };
    core.add_folder(json!({"path": path}))
}
