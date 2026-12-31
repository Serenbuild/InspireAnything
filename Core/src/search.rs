//! 目录遍历、全文搜索和文件名模糊匹配，都在本机完成。

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI32, AtomicUsize, Ordering};
use std::sync::Mutex;
use std::time::UNIX_EPOCH;

const SKIP: &[&str] = &["node_modules", "target", "DerivedData", "Pods", "__pycache__", "venv"];
const TEXT: &[&str] = &[
    "md", "markdown", "mdown", "txt", "text", "swift", "rs", "js", "jsx", "mjs", "cjs", "ts", "tsx", "py", "go", "c", "h", "cpp", "cc",
    "cxx", "hpp", "m", "mm", "metal", "java", "kt", "kts", "scala", "cs", "rb", "php", "lua", "sh", "bash", "zsh", "fish", "sql", "json",
    "jsonc", "yaml", "yml", "toml", "ini", "conf", "env", "properties", "css", "scss", "less", "html", "xml", "svg", "plist", "vue", "diff",
    "patch", "log", "csv", "tsv", "tex", "cmake", "gradle",
];
const LIMIT: usize = 50_000;

pub struct Entry {
    pub path: String, // 相对根目录
    pub dir: bool,
    pub modified: f64,
}

pub fn textual(p: &Path) -> bool {
    p.extension().and_then(|e| e.to_str()).is_some_and(|e| TEXT.contains(&e.to_ascii_lowercase().as_str()))
}

/// 列出目录树。隐藏文件、依赖目录和非文本文件不列；不跟随符号链接，避免绕圈。
pub fn walk(root: &Path) -> Vec<Entry> {
    let mut out = vec![];
    let mut stack: Vec<PathBuf> = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(list) = fs::read_dir(&dir) else { continue };
        for e in list.flatten() {
            let name = e.file_name();
            let name = name.to_string_lossy();
            let Ok(kind) = e.file_type() else { continue };
            if name.starts_with('.') || kind.is_symlink() || kind.is_dir() && SKIP.contains(&&*name) {
                continue;
            }
            let path = e.path();
            if !kind.is_dir() && !textual(&path) {
                continue;
            }
            let modified = e.metadata().ok().and_then(|m| m.modified().ok()).and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0.0, |d| d.as_secs_f64());
            if let Ok(rel) = path.strip_prefix(root) {
                out.push(Entry { path: rel.to_string_lossy().into_owned(), dir: kind.is_dir(), modified });
            }
            if out.len() >= LIMIT {
                return out;
            }
            if kind.is_dir() {
                stack.push(path);
            }
        }
    }
    out
}

pub struct Hit {
    pub path: String,
    pub line: usize,
    pub col: usize, // UTF-16
    pub len: usize,
    pub preview: String,
    pub at: usize, // 预览里的位置，UTF-16
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    // needle 已转小写
    let (a, b) = (needle[0], needle[0].to_ascii_uppercase());
    let last = hay.len().checked_sub(needle.len())?;
    (0..=last).find(|i| (hay[*i] == a || hay[*i] == b) && hay[*i..*i + needle.len()].iter().zip(needle).all(|(x, y)| x.to_ascii_lowercase() == *y))
}
fn units(s: &[u8]) -> usize {
    String::from_utf8_lossy(s).encode_utf16().count()
}

pub fn search(root: &Path, query: &str, limit: usize, cancel: &AtomicI32) -> Vec<Hit> {
    let needle = query.trim().to_ascii_lowercase().into_bytes();
    if needle.is_empty() {
        return vec![];
    }
    let mut files: Vec<Entry> = walk(root).into_iter().filter(|e| !e.dir).collect();
    files.sort_by(|a, b| b.modified.total_cmp(&a.modified));
    let next = AtomicUsize::new(0);
    let total = AtomicUsize::new(0);
    let found: Mutex<Vec<(usize, Vec<Hit>)>> = Mutex::new(vec![]);
    let workers = std::thread::available_parallelism().map_or(4, |n| n.get()).min(8);
    std::thread::scope(|s| {
        for _ in 0..workers {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                if i >= files.len() || cancel.load(Ordering::Relaxed) != 0 || total.load(Ordering::Relaxed) >= limit {
                    break;
                }
                let path = root.join(&files[i].path);
                if fs::metadata(&path).map_or(true, |m| m.len() > 16 << 20) {
                    continue;
                }
                let Ok(data) = fs::read(&path) else { continue };
                if data.iter().take(4096).any(|b| *b == 0) || find(&data, &needle).is_none() {
                    continue;
                }
                let mut hits = vec![];
                for (n, line) in data.split(|b| *b == 10).enumerate() {
                    let Some(at) = find(line, &needle) else { continue };
                    let line = line.strip_suffix(b"\r").unwrap_or(line);
                    // 预览从命中处往前留一点上下文
                    let mut from = at.saturating_sub(48);
                    while from > 0 && line[from] & 0xc0 == 0x80 {
                        from -= 1;
                    }
                    let lead = line[from..at].iter().take_while(|b| **b == 32 || **b == 9).count();
                    from += lead;
                    let mut to = (at + needle.len() + 160).min(line.len());
                    while to < line.len() && line[to] & 0xc0 == 0x80 {
                        to += 1;
                    }
                    let cut = from > lead && from > 0 && line[..from].iter().any(|b| *b != 32 && *b != 9);
                    hits.push(Hit {
                        path: files[i].path.clone(),
                        line: n,
                        col: units(&line[..at]),
                        len: units(&line[at..(at + needle.len()).min(line.len())]),
                        preview: format!("{}{}", if cut { "…" } else { "" }, String::from_utf8_lossy(&line[from..to])),
                        at: cut as usize + units(&line[from..at]),
                    });
                    if hits.len() >= 20 {
                        break; // 每个文件最多列 20 处
                    }
                }
                total.fetch_add(hits.len(), Ordering::Relaxed);
                found.lock().unwrap().push((i, hits));
            });
        }
    });
    let mut found = found.into_inner().unwrap();
    found.sort_by_key(|f| f.0);
    found.into_iter().flat_map(|f| f.1).take(limit).collect()
}

/// 模糊匹配得分，0 表示不匹配。连续命中、词首命中和文件名命中加分。
pub fn fuzzy(query: &str, path: &str) -> i32 {
    let q: Vec<char> = query.to_lowercase().chars().filter(|c| !c.is_whitespace()).collect();
    let p: Vec<char> = path.to_lowercase().chars().collect();
    if q.is_empty() {
        return 1;
    }
    let name = p.iter().rposition(|c| *c == '/').map_or(0, |i| i + 1);
    let run = |from: usize| -> i32 {
        let (mut k, mut score, mut last) = (0, 0, usize::MAX);
        for i in from..p.len() {
            if k < q.len() && p[i] == q[k] {
                score += 10;
                if last != usize::MAX && last + 1 == i {
                    score += 15;
                }
                if i == 0 || matches!(p[i - 1], '/' | ' ' | '-' | '_' | '.') {
                    score += 12;
                }
                if i >= name {
                    score += 8;
                }
                last = i;
                k += 1;
            }
        }
        if k == q.len() { score } else { 0 }
    };
    let best = run(name).max(run(0));
    if best == 0 { 0 } else { (best * 4 - (p.len() as i32).min(80)).max(1) }
}
