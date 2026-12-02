//! Scans tools/sample-library (download it with `make sample-library`) and
//! reads every book through the local API, as the web app would.

use std::path::Path;

use monterrey_core::{Core, Request, Store};
use serde_json::Value;

fn get(core: &Core, url: &str) -> (u16, Value) {
    let (path, query) = url.split_once('?').unwrap_or((url, ""));
    let r = core.handle(&Request { method: "GET", path, query, body: b"" });
    (r.status, serde_json::from_slice(&r.body).unwrap_or(Value::Null))
}

#[test]
fn reads_the_sample_library() {
    let books = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/sample-library/books");
    if !books.is_dir() {
        eprintln!("skipping: {} is missing", books.display());
        return;
    }
    let tmp = std::env::temp_dir().join(format!("monterrey-core-test-{}", std::process::id()));
    let core = Core::new(Store::open(tmp.join("data"), tmp.join("cache")));
    let report = core.store.add_folder(&books).expect("scan");
    assert!(report.added > 0, "{report:?}");

    let (status, list) = get(&core, "/api/books?sort=title&limit=500");
    assert_eq!(status, 200);
    let items = list["items"].as_array().unwrap();
    assert_eq!(items.len(), report.added);
    for item in items {
        let id = item["id"].as_str().unwrap();
        let (status, detail) = get(&core, &format!("/api/books/{id}"));
        assert_eq!(status, 200, "{id}");
        if detail["format"] == "epub" {
            let (s, manifest) = get(&core, &format!("/api/books/{id}/pub/manifest.json"));
            assert_eq!(s, 200, "{}", detail["title"]);
            let (_, positions) = get(&core, &format!("/api/books/{id}/pub/~readium/positions.json"));
            assert_eq!(positions["total"], detail["pageCount"], "{}", detail["title"]);
            let first = manifest["readingOrder"][0]["href"].as_str().unwrap();
            let r = core.handle(&Request {
                method: "GET",
                path: &format!("/api/books/{id}/pub/{first}"),
                query: "",
                body: b"",
            });
            assert_eq!(r.status, 200, "{} {first}", detail["title"]);
        } else {
            let (s, pages) = get(&core, &format!("/api/books/{id}/pages"));
            assert_eq!(s, 200);
            let url = pages["pages"][0]["url"].as_str().unwrap().to_string();
            let r = core.handle(&Request { method: "GET", path: &url, query: "w=320", body: b"" });
            assert_eq!(r.status, 200, "{}", detail["title"]);
        }
    }
    let (_, home) = get(&core, "/api/home");
    assert_eq!(home["total"].as_u64().unwrap() as usize, items.len());
    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn middlemarch_contents_and_search() {
    let file = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../tools/sample-library/books/Books/george-eliot_middlemarch.epub");
    if !file.is_file() {
        eprintln!("skipping: {} is missing", file.display());
        return;
    }
    let tmp = std::env::temp_dir().join(format!("monterrey-core-mm-{}", std::process::id()));
    let core = Core::new(Store::open(tmp.join("data"), tmp.join("cache")));
    let id = core.store.add_file(&file, None).unwrap();
    let (_, d) = get(&core, &format!("/api/books/{id}"));
    assert_eq!(d["title"], "Middlemarch");
    assert_eq!(d["authors"][0], "George Eliot");
    assert!(d["wordCount"].as_u64().unwrap() > 300_000);
    assert!(d["contents"].as_array().unwrap().len() > 80);
    assert!(d["cover"].is_object());
    let (s, found) = get(&core, &format!("/api/books/{id}/search?q=Dorothea&limit=5"));
    assert_eq!(s, 200);
    assert_eq!(found["results"].as_array().unwrap().len(), 5, "{found}");
    assert!(found["total"].as_u64().unwrap() > 100);
    let _ = std::fs::remove_dir_all(&tmp);
}
