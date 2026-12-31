//! C 接口。指针只在本次调用期间有效；insp_read 给出的指针到下一次调用前有效。
#![allow(clippy::missing_safety_doc)]

use crate::editor::{Editor, Kind, Metrics, Probe, Run, Sel, PROBE};
use crate::{lexer, markdown as md, search};
use std::ffi::c_void;
use std::path::Path;
use std::sync::atomic::AtomicI32;

unsafe fn units<'a>(p: *const u16, n: usize) -> &'a [u16] {
    if n == 0 { &[] } else { std::slice::from_raw_parts(p, n) }
}
unsafe fn string<'a>(p: *const u8, n: usize) -> &'a str {
    if n == 0 { "" } else { std::str::from_utf8(std::slice::from_raw_parts(p, n)).unwrap_or("") }
}

#[repr(C)]
pub struct Range { a: usize, b: usize }
#[repr(C)]
pub struct Cursor { anchor: usize, head: usize, goal: f32 }
#[repr(C)]
pub struct LineView {
    text: *const u16,
    len: usize,
    runs: *const Run,
    run_count: usize,
    links: *const [u32; 4],
    link_count: usize,
    key: u64,
    stamp: u32,
    class: u8,
    quote: u8,
    level: u8,
    ordered: u8,
    task: u8,
    lang: u8,
    quote_end: u16,
    marker: u16,
    content: u16,
}

#[no_mangle]
pub extern "C" fn insp_probe(p: Probe) {
    let _ = PROBE.set(p);
}
#[no_mangle]
pub unsafe extern "C" fn insp_lang(p: *const u8, n: usize) -> u8 {
    lexer::find(string(p, n))
}
#[no_mangle]
pub unsafe extern "C" fn insp_lang_label(lang: u8, out: *mut u8, cap: usize) -> usize {
    let s = lexer::label(lang).as_bytes();
    let n = s.len().min(cap);
    std::ptr::copy_nonoverlapping(s.as_ptr(), out, n);
    n
}
/// 从 UTF-8 打开，CRLF 统一成 LF。不是合法 UTF-8 时返回空。kind：0 纯文本 1 Markdown 2 代码。
#[no_mangle]
pub unsafe extern "C" fn insp_open(p: *const u8, n: usize, kind: i32, lang: u8, crlf: *mut u8) -> *mut Editor {
    let bytes = if n == 0 { &[][..] } else { std::slice::from_raw_parts(p, n) };
    let Ok(s) = std::str::from_utf8(bytes) else { return std::ptr::null_mut() };
    // 只有全篇都是 CRLF 才统一处理；混用换行的文件原样保留，免得一保存就改动全文
    let pairs = s.matches("\r\n").count();
    let has = pairs > 0 && pairs == s.bytes().filter(|b| *b == 10).count();
    *crlf = has as u8;
    let mut text: Vec<u16> = Vec::with_capacity(n);
    if has { text.extend(s.replace("\r\n", "\n").encode_utf16()) } else { text.extend(s.encode_utf16()) }
    text.shrink_to_fit();
    Box::into_raw(Box::new(Editor::new(text, kind == 1, if kind == 2 { lang } else { 0 })))
}
#[no_mangle]
pub unsafe extern "C" fn insp_free(e: *mut Editor) {
    if !e.is_null() {
        drop(Box::from_raw(e));
    }
}
/// 导出 UTF-8 全文，通过回调交出去。
#[no_mangle]
pub unsafe extern "C" fn insp_export(e: &mut Editor, crlf: u8, ctx: *mut c_void, f: extern "C" fn(*mut c_void, *const u8, usize)) {
    let mut s = String::from_utf16_lossy(e.buf.all());
    if crlf != 0 {
        s = s.replace('\n', "\r\n");
    }
    f(ctx, s.as_ptr(), s.len());
}
#[no_mangle]
pub extern "C" fn insp_len(e: &Editor) -> usize { e.buf.len() }
#[no_mangle]
pub extern "C" fn insp_lines(e: &Editor) -> usize { e.buf.lines() }
#[no_mangle]
pub extern "C" fn insp_rev(e: &Editor) -> u64 { e.rev }
#[no_mangle]
pub extern "C" fn insp_line_of(e: &Editor, at: usize) -> usize { e.buf.line_of(at.min(e.buf.len())) }
#[no_mangle]
pub extern "C" fn insp_line_range(e: &Editor, line: usize) -> Range {
    let line = line.min(e.buf.lines() - 1);
    Range { a: e.buf.line_start(line), b: e.buf.line_end(line) }
}
#[no_mangle]
pub unsafe extern "C" fn insp_text(e: &mut Editor, a: usize, b: usize, out: *mut u16) -> usize {
    let s = e.buf.slice(a, b);
    std::ptr::copy_nonoverlapping(s.as_ptr(), out, s.len());
    s.len()
}
#[no_mangle]
pub extern "C" fn insp_stamp(e: &Editor, line: usize) -> u32 { e.stamps.get(line).copied().unwrap_or(0) }
#[no_mangle]
pub extern "C" fn insp_class(e: &Editor, line: usize) -> u8 { e.blocks.get(line).map_or(0, |b| b.class as u8) }
#[no_mangle]
pub extern "C" fn insp_key(e: &mut Editor, line: usize) -> u64 { e.line_key(line.min(e.buf.lines() - 1)) }
#[no_mangle]
pub extern "C" fn insp_read(e: &mut Editor, line: usize) -> LineView {
    let line = line.min(e.buf.lines() - 1);
    let key = e.read(line);
    let b = e.blocks[line];
    LineView {
        text: e.text.as_ptr(), len: e.text.len(), runs: e.runs.as_ptr(), run_count: e.runs.len(),
        links: e.links.as_ptr(), link_count: e.links.len(), key, stamp: e.stamps[line], class: b.class as u8,
        quote: b.quote, level: b.level, ordered: b.ordered as u8, task: b.task, lang: b.out.lang,
        quote_end: b.quote_end, marker: b.marker, content: b.content,
    }
}
#[no_mangle]
pub extern "C" fn insp_table(e: &Editor, line: usize, out: &mut Range) -> bool {
    match e.table_range(line) {
        Some((a, b)) => { *out = Range { a, b }; true }
        None => false,
    }
}
/// 单元格范围，或在分隔行上取对齐方式（放在 a 里）。
#[no_mangle]
pub unsafe extern "C" fn insp_cells(e: &mut Editor, line: usize, align: bool, out: *mut Range, cap: usize) -> usize {
    let t = e.buf.copy(e.buf.line_start(line), e.buf.line_end(line));
    let v: Vec<(usize, usize)> = if align { md::aligns(&t).into_iter().map(|a| (a as usize, 0)).collect() } else { md::cells(&t) };
    for (i, c) in v.iter().take(cap).enumerate() {
        *out.add(i) = Range { a: c.0, b: c.1 };
    }
    v.len().min(cap)
}

// 行高
#[no_mangle]
pub extern "C" fn insp_metrics(e: &mut Editor, line: f32, heading: &[f32; 6], row: f32) {
    e.metrics = Metrics { line, heading: *heading, row };
    e.estimate_all();
}
#[no_mangle]
pub extern "C" fn insp_height(e: &Editor, line: usize) -> f32 { e.heights.get(line) }
#[no_mangle]
pub extern "C" fn insp_set_height(e: &mut Editor, line: usize, h: f32) -> bool { e.heights.set(line, h) }
#[no_mangle]
pub extern "C" fn insp_y(e: &mut Editor, line: usize) -> f64 { e.heights.y(line) }
#[no_mangle]
pub extern "C" fn insp_total(e: &mut Editor) -> f64 { e.heights.total() }
#[no_mangle]
pub extern "C" fn insp_line_at(e: &mut Editor, y: f64) -> usize { e.heights.line_at(y) }

// 选区
#[no_mangle]
pub extern "C" fn insp_sel_count(e: &Editor) -> usize { e.sels.len() }
#[no_mangle]
pub extern "C" fn insp_sel_main(e: &Editor) -> usize { e.main }
#[no_mangle]
pub unsafe extern "C" fn insp_sels(e: &Editor, out: *mut Cursor) {
    for (i, s) in e.sels.iter().enumerate() {
        *out.add(i) = Cursor { anchor: s.anchor, head: s.head, goal: s.goal };
    }
}
#[no_mangle]
pub unsafe extern "C" fn insp_set_sels(e: &mut Editor, p: *const Cursor, n: usize, main: usize) {
    let v = (0..n).map(|i| { let c = &*p.add(i); Sel { anchor: c.anchor, head: c.head, goal: c.goal } }).collect();
    e.set_sels(v, main);
}
/// 拖选期间保持显示不变，松手再更新。
#[no_mangle]
pub extern "C" fn insp_hold(e: &mut Editor, on: bool) {
    e.hold = on;
    if !on {
        e.sync_reveal();
    }
}
#[no_mangle]
pub extern "C" fn insp_source(e: &mut Editor, on: bool) {
    e.source = on;
    for i in 0..e.stamps.len() {
        e.stamps[i] = e.stamps[i].wrapping_add(1 << 30);
    }
    e.estimate_all();
}

// 编辑
#[no_mangle]
pub unsafe extern "C" fn insp_insert(e: &mut Editor, p: *const u16, n: usize, typed: bool) { e.insert(units(p, n), typed) }
#[no_mangle]
pub unsafe extern "C" fn insp_paste(e: &mut Editor, p: *const u16, n: usize) { e.paste(units(p, n)) }
#[no_mangle]
pub unsafe extern "C" fn insp_replace(e: &mut Editor, a: usize, b: usize, p: *const u16, n: usize) {
    e.finish();
    let len = e.buf.len();
    let (a, b) = (a.min(len), b.min(len).max(a.min(len)));
    e.commit(vec![crate::editor::Edit { a, b, text: units(p, n).to_vec() }], vec![Sel::at(a + n)], 0, Kind::Other);
}
#[no_mangle]
pub unsafe extern "C" fn insp_compose(e: &mut Editor, p: *const u16, n: usize, at: usize, len: usize) { e.compose(units(p, n), (at, len)) }
#[no_mangle]
pub extern "C" fn insp_composing(e: &Editor) -> bool { e.composing() }
#[no_mangle]
pub extern "C" fn insp_finish(e: &mut Editor) { e.finish() }
#[no_mangle]
pub extern "C" fn insp_marked(e: &Editor, out: &mut Range) -> bool {
    e.marked_main().map(|(a, b)| *out = Range { a, b }).is_some()
}
#[no_mangle]
pub unsafe extern "C" fn insp_marked_all(e: &Editor, out: *mut Range, cap: usize) -> usize {
    let m = e.marked();
    for (i, r) in m.iter().take(cap).enumerate() {
        *out.add(i) = Range { a: r.0, b: r.1 };
    }
    m.len().min(cap)
}
#[no_mangle]
pub unsafe extern "C" fn insp_erase_to(e: &mut Editor, p: *const usize, n: usize) {
    let t = std::slice::from_raw_parts(p, n).to_vec();
    e.erase_to(&t)
}
#[no_mangle]
pub extern "C" fn insp_copy(e: &mut Editor, ctx: *mut c_void, f: extern "C" fn(*mut c_void, *const u16, usize)) -> bool {
    let (t, whole) = e.copy();
    f(ctx, t.as_ptr(), t.len());
    whole
}
#[no_mangle]
pub unsafe extern "C" fn insp_link(e: &mut Editor, p: *const u16, n: usize) { e.link(units(p, n)) }
#[no_mangle]
pub extern "C" fn insp_word(e: &mut Editor, at: usize) -> Range {
    let at = at.min(e.buf.len());
    let (a, b) = e.word_at(at);
    if a == b { Range { a, b: e.step(at, true, false).min(e.buf.line_end(e.buf.line_of(at))) } } else { Range { a, b } }
}
/// 编号见 inspire.h。返回是否有动作。
#[no_mangle]
pub extern "C" fn insp_cmd(e: &mut Editor, cmd: i32, arg: i32) -> bool {
    match cmd {
        1 => e.newline(arg != 0),
        2 => e.backspace(arg != 0),
        3 => e.delete(arg != 0),
        4 => e.tab(arg != 0),
        5 => e.indent(arg != 0),
        10 => e.go(arg & 1 != 0, arg & 2 != 0, arg & 4 != 0),
        20 => return e.undo(),
        21 => return e.redo(),
        30 => e.split_lines(),
        31 => e.next_same(arg != 0),
        32 => e.all_same(),
        33 => e.select_line(),
        34 => return e.single(),
        40 => e.move_lines(arg != 0),
        41 => e.duplicate(),
        42 => e.delete_lines(),
        43 => e.join(),
        44 => e.open_line(arg != 0),
        45 => e.comment(),
        50 => e.wrap(match arg { 0 => "**", 1 => "*", 2 => "`", 3 => "~~", _ => "==" }),
        51 => e.prefix(arg),
        52 => e.fence(),
        53 => e.toggle_task(arg as usize),
        60 => return e.can().0,
        61 => return e.can().1,
        _ => return false,
    }
    true
}

// 查找
#[no_mangle]
pub unsafe extern "C" fn insp_find(e: &mut Editor, p: *const u16, n: usize, case: bool, word: bool) -> usize {
    e.matches = e.search(units(p, n), case, word);
    e.matches.len()
}
#[no_mangle]
pub unsafe extern "C" fn insp_matches(e: &Editor, a: usize, b: usize, out: *mut Range, cap: usize) -> usize {
    let i = e.matches.partition_point(|m| m.1 <= a);
    let mut n = 0;
    for m in e.matches[i..].iter().take_while(|m| m.0 < b).take(cap) {
        *out.add(n) = Range { a: m.0, b: m.1 };
        n += 1;
    }
    n
}
/// 从 at 起找下一处或上一处，返回序号，没有则 -1。
#[no_mangle]
pub extern "C" fn insp_match_from(e: &Editor, at: usize, back: bool, out: &mut Range) -> isize {
    let n = e.matches.len();
    if n == 0 {
        return -1;
    }
    let i = if back { let k = e.matches.partition_point(|m| m.1 <= at); if k == 0 { n - 1 } else { k - 1 } }
        else { e.matches.partition_point(|m| m.0 < at) % n };
    *out = Range { a: e.matches[i].0, b: e.matches[i].1 };
    i as isize
}
#[no_mangle]
pub unsafe extern "C" fn insp_replace_all(e: &mut Editor, p: *const u16, n: usize) -> usize { e.replace_all(units(p, n)) }
#[no_mangle]
pub extern "C" fn insp_count(e: &mut Editor, chars: &mut usize) -> usize {
    let (w, c) = e.count();
    *chars = c;
    w
}

// 文件夹
type WalkFn = extern "C" fn(*mut c_void, *const u8, usize, bool, f64);
#[no_mangle]
pub unsafe extern "C" fn insp_walk(root: *const u8, n: usize, ctx: *mut c_void, f: WalkFn) {
    for e in search::walk(Path::new(string(root, n))) {
        f(ctx, e.path.as_ptr(), e.path.len(), e.dir, e.modified);
    }
}
#[repr(C)]
pub struct HitView {
    path: *const u8, path_len: usize,
    preview: *const u8, preview_len: usize,
    line: usize, col: usize, len: usize, at: usize,
}
#[no_mangle]
pub unsafe extern "C" fn insp_search(root: *const u8, n: usize, q: *const u8, qn: usize, limit: usize, cancel: *const i32,
                                     ctx: *mut c_void, f: extern "C" fn(*mut c_void, *const HitView)) {
    let cancel = &*(cancel as *const AtomicI32);
    for h in search::search(Path::new(string(root, n)), string(q, qn), limit, cancel) {
        let v = HitView { path: h.path.as_ptr(), path_len: h.path.len(), preview: h.preview.as_ptr(), preview_len: h.preview.len(),
                          line: h.line, col: h.col, len: h.len, at: h.at };
        f(ctx, &v);
    }
}
#[no_mangle]
pub unsafe extern "C" fn insp_cancel(flag: *mut i32) {
    (*(flag as *const AtomicI32)).store(1, std::sync::atomic::Ordering::Relaxed);
}
#[no_mangle]
pub unsafe extern "C" fn insp_fuzzy(q: *const u8, qn: usize, p: *const u8, n: usize) -> i32 {
    search::fuzzy(string(q, qn), string(p, n))
}
