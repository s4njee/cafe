//! The local library and reading state, kept as two JSON files in the data folder:
//!
//! - `library.json`: folders and the books found in them (metadata, contents, pages);
//! - `state.json`: shelves, positions, highlights, collections and reading settings.
//!
//! Both are small, so each change rewrites the file (atomically, via a temporary
//! file). Book ids come from the file's fingerprint, so a moved or re-added file
//! keeps its place and highlights.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::comic;
use crate::epub::Epub;
use crate::images::{COVER_SIZES, resize_jpeg};
use crate::model::{Book, EXTRACT_VERSION, Kind};
use crate::util::{fingerprint, now_ms, sort_name, sort_title};

#[derive(Default, Serialize, Deserialize)]
struct LibraryFile {
    #[serde(default)]
    folders: Vec<PathBuf>,
    #[serde(default)]
    books: BTreeMap<String, Book>,
}

#[derive(Default, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Progress {
    pub locator: Value,
    pub total_progression: f64,
    pub progress_updated_at: i64,
}

#[derive(Default, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncItem {
    pub seq: i64,
    pub book_id: String,
    pub kind: String,
    pub id: String,
    pub updated_at: i64,
    pub value: Value,
}

#[derive(Default, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookState {
    #[serde(default)]
    pub status: String,
    #[serde(default)]
    pub status_updated_at: i64,
    #[serde(default)]
    pub last_opened_at: Option<i64>,
    #[serde(default)]
    pub progress: Option<Progress>,
    #[serde(default)]
    pub highlights: BTreeMap<String, SyncItem>,
}

#[derive(Default, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    /// The reader settings (format v2: only values the reader chose).
    pub settings: Value,
    pub updated_at: i64,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct StateFile {
    #[serde(default)]
    books: BTreeMap<String, BookState>,
    #[serde(default)]
    settings: Option<Settings>,
    /// Recent reading-speed samples (words per minute), newest last.
    #[serde(default)]
    speed_samples: Vec<f64>,
    /// Collection name -> book id -> when added.
    #[serde(default)]
    collections: BTreeMap<String, BTreeMap<String, i64>>,
    #[serde(default)]
    seq: i64,
}

pub struct Store {
    data_dir: PathBuf,
    cache_dir: PathBuf,
    library: Mutex<LibraryFile>,
    state: Mutex<StateFile>,
}

/// The outcome of scanning a folder.
#[derive(Default, Debug, Serialize)]
pub struct ScanReport {
    pub added: usize,
    pub updated: usize,
    pub removed: usize,
    pub failed: Vec<(PathBuf, String)>,
}

impl Store {
    pub fn open(data_dir: PathBuf, cache_dir: PathBuf) -> Self {
        let _ = fs::create_dir_all(&data_dir);
        let library = read_json(&data_dir.join("library.json")).unwrap_or_default();
        let state = read_json(&data_dir.join("state.json")).unwrap_or_default();
        Self { data_dir, cache_dir, library: Mutex::new(library), state: Mutex::new(state) }
    }

    pub fn cache_dir(&self) -> &Path {
        &self.cache_dir
    }

    pub fn cover_path(&self, id: &str, size: &str) -> PathBuf {
        self.data_dir.join("covers").join(format!("{id}-{size}.jpg"))
    }

    // --- library ------------------------------------------------------------

    pub fn book(&self, id: &str) -> Option<Book> {
        self.library.lock().ok()?.books.get(id).cloned()
    }

    pub fn books(&self) -> Vec<Book> {
        self.library.lock().map(|l| l.books.values().cloned().collect()).unwrap_or_default()
    }

    pub fn folders(&self) -> Vec<PathBuf> {
        self.library.lock().map(|l| l.folders.clone()).unwrap_or_default()
    }

    /// Adds (or refreshes) one file and returns its book id.
    pub fn add_file(&self, path: &Path, folder: Option<&Path>) -> Result<String, String> {
        let path = path.canonicalize().map_err(|e| format!("{}: {e}", path.display()))?;
        let kind = Kind::from_path(&path).ok_or("Monterrey opens EPUB, CBZ and CBR files.")?;
        let meta = fs::metadata(&path).map_err(|e| e.to_string())?;
        let mtime = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0);

        // Unchanged since the last look: nothing to read.
        if let Ok(lib) = self.library.lock()
            && let Some(b) = lib.books.values().find(|b| b.path == path)
            && b.size == meta.len()
            && b.mtime == mtime
            && b.extract_version == EXTRACT_VERSION
        {
            return Ok(b.id.clone());
        }
        let fp = fingerprint(&path).map_err(|e| e.to_string())?;
        let id = fp[..20].to_string();
        // Same content elsewhere (moved or copied): keep the record, update the path.
        let known = self.library.lock().ok().and_then(|lib| lib.books.get(&id).cloned());
        if let Some(mut b) = known.filter(|b| b.extract_version == EXTRACT_VERSION) {
            b.path = path.clone();
            b.mtime = mtime;
            if folder.is_some() {
                b.folder = folder.map(Path::to_path_buf);
            }
            self.put_book(b);
            return Ok(id);
        }

        let now = now_ms();
        let mut book = Book {
            id: id.clone(),
            path: path.clone(),
            kind,
            fingerprint: fp,
            size: meta.len(),
            mtime,
            added_at: now,
            updated_at: now,
            extract_version: EXTRACT_VERSION,
            folder: folder.map(Path::to_path_buf),
            title: String::new(),
            sort_title: String::new(),
            subtitle: String::new(),
            authors: Vec::new(),
            series: String::new(),
            series_index: None,
            year: None,
            language: String::new(),
            publisher: String::new(),
            description: String::new(),
            identifiers: Vec::new(),
            reading_direction: "ltr".into(),
            page_count: 0,
            word_count: 0,
            has_cover: false,
            spine: Vec::new(),
            toc: Vec::new(),
            pages: Vec::new(),
        };
        let cover = match kind {
            Kind::Epub => {
                let epub = Epub::open(&path)?;
                let m = &epub.meta;
                book.title = m.title.clone();
                book.sort_title = m.sort_title.clone();
                book.subtitle = m.subtitle.clone();
                book.authors = m.authors.clone();
                book.series = m.series.clone();
                book.series_index = m.series_index;
                book.year = m.year;
                book.language = m.language.clone();
                book.publisher = m.publisher.clone();
                book.description = m.description.clone();
                book.identifiers = m.identifiers.clone();
                book.reading_direction = if m.rtl { "rtl" } else { "ltr" }.into();
                book.page_count = m.page_count;
                book.word_count = m.word_count;
                book.spine = m.spine.clone();
                book.toc = m.toc.clone();
                m.cover.as_ref().and_then(|href| epub.read(href))
            }
            Kind::Cbz | Kind::Cbr => {
                let scanned = comic::scan(&path, kind)?;
                comic_metadata(&mut book, scanned.info.as_ref());
                book.page_count = scanned.pages.len();
                book.pages = scanned.pages;
                scanned.cover
            }
        };
        if let Some(data) = cover {
            book.has_cover = self.write_covers(&id, &data);
        }
        if let Some(old) = self.book(&id) {
            book.added_at = old.added_at;
        }
        self.put_book(book);
        Ok(id)
    }

    fn write_covers(&self, id: &str, data: &[u8]) -> bool {
        let _ = fs::create_dir_all(self.data_dir.join("covers"));
        COVER_SIZES.iter().all(|(name, width)| match resize_jpeg(data, *width) {
            Some(jpeg) => write_atomic(&self.cover_path(id, name), &jpeg).is_ok(),
            None => false,
        })
    }

    fn put_book(&self, book: Book) {
        if let Ok(mut lib) = self.library.lock() {
            // One record per file: drop an older id that pointed at this path.
            lib.books.retain(|k, b| *k == book.id || b.path != book.path);
            lib.books.insert(book.id.clone(), book);
            let _ = write_json(&self.data_dir.join("library.json"), &*lib);
        }
    }

    /// Adds a folder (if new) and scans it.
    pub fn add_folder(&self, folder: &Path) -> Result<ScanReport, String> {
        let folder = folder.canonicalize().map_err(|e| format!("{}: {e}", folder.display()))?;
        if !folder.is_dir() {
            return Err(format!("{} is not a folder", folder.display()));
        }
        if let Ok(mut lib) = self.library.lock()
            && !lib.folders.contains(&folder)
        {
            lib.folders.push(folder.clone());
            let _ = write_json(&self.data_dir.join("library.json"), &*lib);
        }
        Ok(self.scan_folder(&folder))
    }

    /// Stops showing a folder's books (their reading state is kept).
    pub fn remove_folder(&self, folder: &Path) {
        if let Ok(mut lib) = self.library.lock() {
            lib.folders.retain(|f| f != folder);
            lib.books.retain(|_, b| b.folder.as_deref() != Some(folder));
            let _ = write_json(&self.data_dir.join("library.json"), &*lib);
        }
    }

    /// Finds books under `folder` (nested folders included), adds new and
    /// changed files, and drops books whose files are gone.
    pub fn scan_folder(&self, folder: &Path) -> ScanReport {
        let mut report = ScanReport::default();
        let mut files = Vec::new();
        walk(folder, &mut files, 0);
        let before: Vec<(String, PathBuf)> =
            self.books().into_iter().filter(|b| b.folder.as_deref() == Some(folder)).map(|b| (b.id, b.path)).collect();
        let mut seen = std::collections::HashSet::new();
        for file in &files {
            let existed = before.iter().any(|(_, p)| p == file);
            match self.add_file(file, Some(folder)) {
                Ok(id) => {
                    seen.insert(id);
                    if existed {
                        report.updated += 1;
                    } else {
                        report.added += 1;
                    }
                }
                Err(e) => report.failed.push((file.clone(), e)),
            }
        }
        if let Ok(mut lib) = self.library.lock() {
            let gone: Vec<String> = before
                .iter()
                .filter(|(id, path)| !seen.contains(id) && !path.exists())
                .map(|(id, _)| id.clone())
                .collect();
            for id in &gone {
                lib.books.remove(id);
            }
            report.removed = gone.len();
            if !gone.is_empty() {
                let _ = write_json(&self.data_dir.join("library.json"), &*lib);
            }
        }
        report
    }

    // --- reading state --------------------------------------------------------

    pub fn state(&self, id: &str) -> BookState {
        self.state.lock().ok().and_then(|s| s.books.get(id).cloned()).unwrap_or_default()
    }

    fn update_state<R>(&self, f: impl FnOnce(&mut StateFile) -> R) -> R {
        let mut s = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let out = f(&mut s);
        let _ = write_json(&self.data_dir.join("state.json"), &*s);
        out
    }

    /// Sets the shelf status (Some("") clears it) and/or marks the book opened.
    pub fn set_status(&self, id: &str, status: Option<&str>, opened: bool, updated_at: i64) -> BookState {
        let now = now_ms();
        let at = if updated_at > 0 { updated_at } else { now };
        self.update_state(|s| {
            let st = s.books.entry(id.to_string()).or_default();
            if let Some(status) = status
                && at >= st.status_updated_at
            {
                st.status = status.to_string();
                st.status_updated_at = at;
            }
            if opened {
                st.last_opened_at = Some(now);
            }
            st.clone()
        })
    }

    /// Saves a position if it's newer than the stored one (last write wins).
    pub fn set_progress(&self, id: &str, progress: Progress) -> Progress {
        self.update_state(|s| {
            let st = s.books.entry(id.to_string()).or_default();
            if st.progress.as_ref().is_none_or(|p| progress.progress_updated_at >= p.progress_updated_at) {
                st.progress = Some(progress);
            }
            st.progress.clone().unwrap_or_default()
        })
    }

    pub fn highlights(&self, id: &str) -> Vec<SyncItem> {
        self.state(id).highlights.into_values().collect()
    }

    pub fn put_highlight(&self, book: &str, id: &str, updated_at: i64, value: Value) -> SyncItem {
        self.update_state(|s| {
            s.seq += 1;
            let seq = s.seq;
            let st = s.books.entry(book.to_string()).or_default();
            let item =
                SyncItem { seq, book_id: book.into(), kind: "highlight".into(), id: id.into(), updated_at, value };
            match st.highlights.get(id) {
                Some(old) if old.updated_at > updated_at => old.clone(),
                _ => {
                    st.highlights.insert(id.to_string(), item.clone());
                    item
                }
            }
        })
    }

    pub fn settings(&self) -> Option<Settings> {
        self.state.lock().ok()?.settings.clone()
    }

    pub fn put_settings(&self, settings: Value, updated_at: i64) -> Settings {
        self.update_state(|s| {
            if s.settings.as_ref().is_none_or(|old| updated_at >= old.updated_at) {
                s.settings = Some(Settings { settings, updated_at });
            }
            s.settings.clone().unwrap_or_default()
        })
    }

    /// Adds reading-speed samples and returns (median words per minute, samples kept).
    pub fn add_speed_samples(&self, samples: &[f64]) -> (f64, usize) {
        self.update_state(|s| {
            s.speed_samples.extend_from_slice(samples);
            let excess = s.speed_samples.len().saturating_sub(200);
            s.speed_samples.drain(..excess);
            (median(&s.speed_samples), s.speed_samples.len())
        })
    }

    /// Words per minute: the median of recent samples once there are enough, else 250.
    pub fn reading_speed(&self) -> f64 {
        let samples = self.state.lock().map(|s| s.speed_samples.clone()).unwrap_or_default();
        if samples.len() < 10 { 250.0 } else { median(&samples) }
    }

    pub fn collections(&self) -> BTreeMap<String, BTreeMap<String, i64>> {
        self.state.lock().map(|s| s.collections.clone()).unwrap_or_default()
    }

    pub fn set_collection(&self, book: &str, name: &str, deleted: bool, updated_at: i64) {
        self.update_state(|s| {
            let c = s.collections.entry(name.to_string()).or_default();
            if deleted {
                c.remove(book);
            } else {
                c.insert(book.to_string(), updated_at);
            }
            if c.is_empty() {
                s.collections.remove(name);
            }
        })
    }
}

fn median(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 250.0;
    }
    let mut v = values.to_vec();
    v.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    v[v.len() / 2]
}

/// Comic metadata from ComicInfo.xml, else guessed from the file name (as on the server).
fn comic_metadata(book: &mut Book, info: Option<&comic::ComicInfo>) {
    let stem = book.path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    book.title = stem.clone();
    if let Some((series, number)) = guess_series(&stem) {
        book.series = series;
        book.series_index = number.parse().ok();
    }
    if let Some(info) = info {
        if !info.series.is_empty() {
            book.series = info.series.clone();
        }
        if let Ok(n) = info.number.trim().parse() {
            book.series_index = Some(n);
        }
        book.title = match (info.title.is_empty(), info.series.is_empty(), info.number.is_empty()) {
            (false, false, false) => format!("{} #{}: {}", info.series, info.number, info.title),
            (false, _, _) => info.title.clone(),
            (true, false, false) => format!("{} #{}", info.series, info.number),
            _ => book.title.clone(),
        };
        book.description = info.summary.clone();
        for credit in [&info.writer, &info.penciller] {
            for name in credit.split(',').map(str::trim).filter(|n| !n.is_empty()) {
                if !book.authors.iter().any(|a| a == name) {
                    book.authors.push(name.to_string());
                }
            }
        }
        book.year = info.year;
        book.language = info.language.clone();
        book.publisher = info.publisher.clone();
        if info.right_to_left() {
            book.reading_direction = "rtl".into();
        }
    }
    book.sort_title = sort_title(&book.title);
}

/// "Akira 01" -> ("Akira", "01"): a trailing number after a name.
fn guess_series(stem: &str) -> Option<(String, String)> {
    let stem = stem.trim();
    let digits = stem.chars().rev().take_while(|c| c.is_ascii_digit()).count();
    if digits == 0 || digits == stem.len() {
        return None;
    }
    let (name, number) = stem.split_at(stem.len() - digits);
    let name = name.trim_end_matches(|c: char| c.is_whitespace() || c == '#' || c == '-' || c == '_').trim();
    (!name.is_empty()).then(|| (name.to_string(), number.to_string()))
}

/// Book files under `dir`, skipping hidden folders; at most 8 levels deep.
fn walk(dir: &Path, out: &mut Vec<PathBuf>, depth: usize) {
    if depth > 8 {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else { return };
    let mut entries: Vec<_> = entries.flatten().collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        if e.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        let path = e.path();
        let Ok(kind) = e.file_type() else { continue };
        if kind.is_dir() {
            walk(&path, out, depth + 1);
        } else if Kind::from_path(&path).is_some() && e.metadata().is_ok_and(|m| m.len() > 0) {
            out.push(path);
        }
    }
}

fn read_json<T: serde::de::DeserializeOwned>(path: &Path) -> Option<T> {
    let bytes = fs::read(path).ok()?;
    match serde_json::from_slice(&bytes) {
        Ok(v) => Some(v),
        Err(e) => {
            // Keep the unreadable file for inspection rather than overwriting it.
            eprintln!("monterrey: {} is unreadable ({e}); starting fresh", path.display());
            let _ = fs::rename(path, path.with_extension("json.broken"));
            None
        }
    }
}

fn write_json<T: Serialize>(path: &Path, value: &T) -> std::io::Result<()> {
    write_atomic(path, &serde_json::to_vec(value).map_err(std::io::Error::other)?)
}

fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, bytes)?;
    fs::rename(&tmp, path)
}

pub(crate) fn author_sort(book: &Book) -> String {
    book.authors.first().map(|a| sort_name(a)).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn series_from_name() {
        assert_eq!(guess_series("Akira 01"), Some(("Akira".into(), "01".into())));
        assert_eq!(guess_series("Saga #12"), Some(("Saga".into(), "12".into())));
        assert_eq!(guess_series("1984"), None);
        assert_eq!(guess_series("Watchmen"), None);
    }
}
