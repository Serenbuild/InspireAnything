//! 编辑引擎：选区、命令、撤销。所有编辑都先整理成一批互不重叠的替换再执行。

use crate::buffer::{Buffer, NL};
use crate::heights::Heights;
use crate::lexer;
use crate::markdown::{self as md, Block, Class, Inline, State};
use std::sync::OnceLock;
use std::time::Instant;

/// 向系统查询字符与词的边界。kind：0 前一字符 1 后一字符 2 前一词 3 后一词 4 所在词首 5 所在词尾。
pub type Probe = extern "C" fn(i32, *const u16, usize, usize) -> usize;
pub static PROBE: OnceLock<Probe> = OnceLock::new();

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Sel {
    pub anchor: usize,
    pub head: usize,
    pub goal: f32, // 上下移动时想保持的横坐标，负数表示没有
}
impl Sel {
    pub fn at(p: usize) -> Self {
        Sel { anchor: p, head: p, goal: -1.0 }
    }
    pub fn new(anchor: usize, head: usize) -> Self {
        Sel { anchor, head, goal: -1.0 }
    }
    pub fn lo(&self) -> usize {
        self.anchor.min(self.head)
    }
    pub fn hi(&self) -> usize {
        self.anchor.max(self.head)
    }
    pub fn empty(&self) -> bool {
        self.anchor == self.head
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Edit {
    pub a: usize,
    pub b: usize,
    pub text: Vec<u16>,
}
fn edit(a: usize, b: usize, text: &str) -> Edit {
    Edit { a, b, text: text.encode_utf16().collect() }
}

struct Step {
    fwd: Vec<Edit>,
    inv: Vec<Edit>,
}
struct Group {
    steps: Vec<Step>,
    before: (Vec<Sel>, usize),
    after: (Vec<Sel>, usize),
    kind: Kind,
    when: Instant,
}
#[derive(Clone, Copy, PartialEq)]
pub enum Kind {
    Type,
    Erase,
    Other,
}
struct Compose {
    inv: Vec<Edit>,
    before: (Vec<Sel>, usize),
    text: Vec<u16>,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Run {
    pub start: u32,
    pub end: u32,
    pub style: u32,
}

#[derive(Clone, Copy)]
pub struct Metrics {
    pub line: f32,
    pub heading: [f32; 6],
    pub row: f32, // 一行能放几个字宽
}

pub struct Editor {
    pub buf: Buffer,
    pub markdown: bool,
    pub lang: u8,
    pub source: bool, // 源码模式：不隐藏任何符号
    pub blocks: Vec<Block>,
    pub stamps: Vec<u32>,
    stamp: u32,
    pub heights: Heights,
    pub metrics: Metrics,
    pub sels: Vec<Sel>,
    pub main: usize,
    reveal: Vec<usize>,
    pub hold: bool,
    undo: Vec<Group>,
    redo: Vec<Group>,
    comp: Option<Compose>,
    pub rev: u64,
    pub matches: Vec<(usize, usize)>,
    inline: Inline,
    pub text: Vec<u16>,
    pub runs: Vec<Run>,
    pub links: Vec<[u32; 4]>,
}

fn word_unit(c: u16) -> bool {
    c == 95 || c > 127 && !(0x2000..0x2070).contains(&c) && !(0x3000..0x3030).contains(&c) && !(0xff00..0xff20).contains(&c)
        || c < 128 && (c as u8).is_ascii_alphanumeric()
}
fn is_cjk(c: u16) -> bool {
    matches!(c, 0x2e80..=0x9fff | 0xf900..=0xfaff | 0xff00..=0xffef)
}
fn fold(c: u16) -> u16 {
    if c < 128 {
        return (c as u8).to_ascii_lowercase() as u16;
    }
    match char::from_u32(c as u32).map(|c| c.to_lowercase()) {
        Some(mut l) if l.len() == 1 => l.next().map_or(c, |x| if (x as u32) < 65536 { x as u16 } else { c }),
        _ => c,
    }
}

impl Editor {
    pub fn new(text: Vec<u16>, markdown: bool, lang: u8) -> Self {
        let mut e = Editor {
            buf: Buffer::new(text), markdown, lang, source: false, blocks: vec![], stamps: vec![], stamp: 0,
            heights: Heights::default(), metrics: Metrics { line: 28.0, heading: [48.0; 6], row: 40.0 },
            sels: vec![Sel::at(0)], main: 0, reveal: vec![0], hold: false, undo: vec![], redo: vec![], comp: None,
            rev: 0, matches: vec![], inline: Inline::default(), text: vec![], runs: vec![], links: vec![],
        };
        e.rebuild();
        e
    }
    /// 全量重算，打开文件或切换类型时用。
    pub fn rebuild(&mut self) {
        let n = self.buf.lines();
        self.blocks = vec![Block::default(); n];
        self.stamps = vec![0; n];
        let mut prev = State::default();
        for i in 0..n {
            let b = self.parse(i, prev);
            prev = b.out;
            self.blocks[i] = b;
            self.stamp += 1;
            self.stamps[i] = self.stamp;
        }
        self.estimate_all();
    }
    pub fn estimate_all(&mut self) {
        let v = (0..self.buf.lines()).map(|i| self.estimate(i)).collect();
        self.heights.reset(v);
    }
    fn estimate(&mut self, line: usize) -> f32 {
        let (a, b) = (self.buf.line_start(line), self.buf.line_end(line));
        let m = self.metrics;
        let w: f32 = self.buf.slice(a, b).iter().map(|c| if *c < 0x2e80 { 0.52 } else { 1.0 }).sum();
        let rows = (w / m.row).ceil().max(1.0);
        let k = self.blocks[line];
        match k.class {
            Class::Heading if !self.source => m.heading[(k.level as usize - 1).min(5)] * (w * 1.3 / m.row).ceil().max(1.0),
            Class::TableDelim if !self.source => 2.0,
            _ => m.line * rows,
        }
    }
    fn parse(&mut self, i: usize, prev: State) -> Block {
        let (a, b) = (self.buf.line_start(i), self.buf.line_end(i));
        if !self.markdown {
            let mut out = prev;
            out.lang = self.lang;
            if self.lang == 0 {
                return Block::default();
            }
            out.lex = lexer::line(self.lang, self.buf.slice(a, b), prev.lex, &mut vec![]);
            return Block { class: Class::Code, out, ..Block::default() };
        }
        let last = i + 1 >= self.buf.lines();
        let end = if last { b } else { self.buf.line_end(i + 1) };
        let both = self.buf.slice(a, end);
        let next = (!last).then(|| &both[b - a + 1..]);
        md::block(&both[..b - a], prev, i == 0, next)
    }
    fn touch(&mut self, i: usize) {
        self.stamp += 1;
        self.stamps[i] = self.stamp;
    }
    /// 从 from 行重算到状态重新吻合为止；[line, to] 一定重算。返回下一处未处理的行。
    fn reparse(&mut self, from: usize, line: usize, to: usize, limit: usize) -> usize {
        let n = self.buf.lines();
        let mut i = from;
        let mut prev = if i == 0 { State::default() } else { self.blocks[i - 1].out };
        while i < n {
            let b = self.parse(i, prev);
            let old = self.blocks[i];
            if b != old || (line..=to).contains(&i) {
                self.blocks[i] = b;
                self.touch(i);
                if self.heights.get(i) == 0.0 {
                    let h = self.estimate(i);
                    self.heights.set(i, h);
                }
            }
            prev = b.out;
            i += 1;
            // 到了下一处改动就停，由那一轮接着算，保证那里的行一定被标记
            if i > to && (b.out == old.out || i >= limit) {
                break;
            }
        }
        i
    }
    fn table(&self, i: usize) -> bool {
        self.blocks.get(i).is_some_and(|b| matches!(b.class, Class::TableHead | Class::TableDelim | Class::TableRow))
    }
    /// 所在表格的首末行。
    pub fn table_range(&self, i: usize) -> Option<(usize, usize)> {
        if !self.table(i) {
            return None;
        }
        let mut a = i;
        while self.blocks[a].class != Class::TableHead && a > 0 && self.table(a - 1) {
            a -= 1;
        }
        let mut b = i;
        while self.table(b + 1) && self.blocks[b + 1].class != Class::TableHead {
            b += 1;
        }
        Some((a, b))
    }

    // —— 执行编辑 ——

    fn apply(&mut self, edits: &[Edit]) -> Vec<Edit> {
        let mut inv = Vec::with_capacity(edits.len());
        let mut delta = 0isize;
        for e in edits {
            let a = (e.a as isize + delta) as usize;
            inv.push(Edit { a, b: a + e.text.len(), text: self.buf.copy(e.a, e.b) });
            delta += e.text.len() as isize - (e.b - e.a) as isize;
        }
        let mut touched: Vec<(usize, usize)> = vec![];
        for e in edits.iter().rev() {
            let s = self.buf.replace(e.a, e.b, &e.text);
            if s.removed + s.added > 0 {
                // 旧的末行信息放到新的末行，后面靠它判断状态是否已经吻合
                let tail = self.blocks[s.line + s.removed];
                self.blocks.splice(s.line + 1..s.line + 1 + s.removed, std::iter::repeat_n(Block::default(), s.added));
                self.blocks[s.line + s.added] = tail;
                self.stamps.splice(s.line + 1..s.line + 1 + s.removed, std::iter::repeat_n(0, s.added));
                self.heights.splice(s.line + 1, s.removed, s.added);
                for t in &mut touched {
                    t.0 = t.0 + s.added - s.removed;
                }
            }
            touched.push((s.line, s.added));
        }
        // 挨着的改动先并成一段，再逐段重算
        let mut spans: Vec<(usize, usize)> = vec![];
        for (line, added) in touched.iter().rev() {
            match spans.last_mut() {
                Some(p) if *line <= p.1 + 2 => p.1 = p.1.max(line + added),
                _ => spans.push((*line, line + added)),
            }
        }
        let mut done = 0;
        for (k, (line, to)) in spans.iter().enumerate() {
            let limit = spans.get(k + 1).map_or(usize::MAX, |s| s.0 - 1);
            done = self.reparse(line.saturating_sub(1).max(done), *line, *to, limit);
        }
        for (line, added) in touched {
            let mut last = None;
            for i in [line.saturating_sub(1), line, line + added, line + added + 1] {
                if let Some(r) = self.table_range(i) {
                    if last != Some(r) {
                        for k in r.0..=r.1.min(r.0 + 5000) {
                            self.touch(k);
                        }
                        last = Some(r);
                    }
                }
            }
        }
        self.rev += 1;
        inv
    }
    fn state(&self) -> (Vec<Sel>, usize) {
        (self.sels.clone(), self.main)
    }
    pub fn set_sels(&mut self, sels: Vec<Sel>, main: usize) {
        let n = self.buf.len();
        let mut v: Vec<(Sel, bool)> = sels
            .into_iter()
            .enumerate()
            .map(|(i, s)| (Sel { anchor: s.anchor.min(n), head: s.head.min(n), goal: s.goal }, i == main))
            .collect();
        if v.is_empty() {
            v.push((Sel::at(0), true));
        }
        v.sort_by_key(|(s, _)| (s.lo(), s.hi()));
        let mut out: Vec<(Sel, bool)> = vec![];
        for (s, m) in v {
            if let Some((p, pm)) = out.last_mut() {
                if s.lo() < p.hi() || s.lo() == p.hi() && (s.empty() || p.empty()) {
                    let (lo, hi) = (p.lo(), p.hi().max(s.hi()));
                    let forward = if s.empty() { p.head >= p.anchor } else { s.head >= s.anchor };
                    *p = if forward { Sel::new(lo, hi) } else { Sel::new(hi, lo) };
                    *pm |= m;
                    continue;
                }
            }
            out.push((s, m));
        }
        self.main = out.iter().position(|x| x.1).unwrap_or(out.len() - 1);
        self.sels = out.into_iter().map(|x| x.0).collect();
        if !self.hold {
            self.sync_reveal();
        }
    }
    pub fn sync_reveal(&mut self) {
        self.reveal = self.sels.iter().map(|s| s.head).collect();
        self.reveal.sort_unstable();
    }
    pub fn commit(&mut self, edits: Vec<Edit>, sels: Vec<Sel>, main: usize, kind: Kind) {
        let edits: Vec<Edit> = edits.into_iter().filter(|e| e.a != e.b || !e.text.is_empty()).collect();
        if edits.is_empty() {
            return self.set_sels(sels, main);
        }
        let before = self.state();
        let inv = self.apply(&edits);
        self.set_sels(sels, main);
        self.redo.clear();
        let step = Step { fwd: edits, inv };
        let after = self.state();
        if let Some(g) = self.undo.last_mut() {
            if kind != Kind::Other && g.kind == kind && g.after.0 == before.0 && g.when.elapsed().as_millis() < 1500 {
                g.steps.push(step);
                g.after = after;
                g.when = Instant::now();
                return;
            }
        }
        self.undo.push(Group { steps: vec![step], before, after, kind, when: Instant::now() });
    }
    pub fn undo(&mut self) -> bool {
        self.finish();
        let Some(g) = self.undo.pop() else { return false };
        for s in g.steps.iter().rev() {
            self.apply(&s.inv);
        }
        self.set_sels(g.before.0.clone(), g.before.1);
        self.redo.push(g);
        true
    }
    pub fn redo(&mut self) -> bool {
        self.finish();
        let Some(mut g) = self.redo.pop() else { return false };
        for s in &g.steps {
            self.apply(&s.fwd);
        }
        self.set_sels(g.after.0.clone(), g.after.1);
        g.kind = Kind::Other;
        self.undo.push(g);
        true
    }
    pub fn can(&self) -> (bool, bool) {
        (!self.undo.is_empty(), !self.redo.is_empty())
    }
    /// 每个选区各换成一段文字。f 返回 (起, 止, 文字, 光标在新文字里的位置)。
    fn each(&mut self, kind: Kind, mut f: impl FnMut(&mut Self, Sel, usize) -> (usize, usize, Vec<u16>, usize)) {
        self.finish();
        let sels = self.sels.clone();
        let mut edits: Vec<Edit> = vec![];
        let mut out = vec![];
        let (mut delta, mut last) = (0isize, 0usize);
        for (i, s) in sels.into_iter().enumerate() {
            let (a, b, text, at) = f(self, s, i);
            let a = a.max(last);
            let b = b.max(a);
            last = b;
            out.push(Sel::at((a as isize + delta) as usize + at));
            delta += text.len() as isize - (b - a) as isize;
            edits.push(Edit { a, b, text });
        }
        // 相邻的两批可能首尾相接，仍是互不重叠的
        self.commit(edits, out, self.main, kind);
    }
    /// 编辑之后，原来的位置跑到哪里。after 表示正好在插入点时落到新文字之后。
    fn mapped(edits: &[Edit], p: usize, after: bool) -> usize {
        let mut delta = 0isize;
        for e in edits {
            if p < e.a || p == e.a && !after {
                break;
            }
            if p <= e.b {
                let at = if after { e.text.len() } else { (p - e.a).min(e.text.len()) };
                return (e.a as isize + delta) as usize + at;
            }
            delta += e.text.len() as isize - (e.b - e.a) as isize;
        }
        (p as isize + delta) as usize
    }
    fn commit_mapped(&mut self, edits: Vec<Edit>) {
        let sels = self.sels.iter().map(|s| Sel::new(Self::mapped(&edits, s.anchor, true), Self::mapped(&edits, s.head, true))).collect();
        self.commit(edits, sels, self.main, Kind::Other);
    }

    // —— 输入法组合 ——

    /// 组合中的文字会同时出现在每个光标处，不进撤销记录。sel 是组合文字内部的选区。
    pub fn compose(&mut self, text: &[u16], sel: (usize, usize)) {
        let before = match self.comp.take() {
            Some(c) => {
                self.apply(&c.inv);
                c.before
            }
            None => self.state(),
        };
        if text.is_empty() {
            return self.set_sels(before.0, before.1);
        }
        let mut edits = vec![];
        let mut out = vec![];
        let mut delta = 0isize;
        for s in &before.0 {
            edits.push(Edit { a: s.lo(), b: s.hi(), text: text.to_vec() });
            let a = (s.lo() as isize + delta) as usize;
            out.push(Sel::new(a + sel.0.min(text.len()), a + (sel.0 + sel.1).min(text.len())));
            delta += text.len() as isize - (s.hi() - s.lo()) as isize;
        }
        let inv = self.apply(&edits);
        self.set_sels(out, before.1);
        self.comp = Some(Compose { inv, before, text: text.to_vec() });
    }
    pub fn cancel(&mut self) {
        self.compose(&[], (0, 0));
    }
    /// 有未上屏的文字就原样上屏。
    pub fn finish(&mut self) {
        if let Some(t) = self.comp.as_ref().map(|c| c.text.clone()) {
            self.cancel();
            self.insert(&t, false);
        }
    }
    pub fn composing(&self) -> bool {
        self.comp.is_some()
    }
    /// 各处组合文字的范围。
    pub fn marked(&self) -> Vec<(usize, usize)> {
        self.comp.as_ref().map_or(vec![], |c| c.inv.iter().map(|e| (e.a, e.b)).collect())
    }
    pub fn marked_main(&self) -> Option<(usize, usize)> {
        self.comp.as_ref().and_then(|c| c.inv.get(c.before.1)).map(|e| (e.a, e.b))
    }

    // —— 边界 ——

    fn probe(&mut self, kind: i32, at: usize) -> usize {
        let line = self.buf.line_of(at);
        let (a, b) = (self.buf.line_start(line), self.buf.line_end(line));
        let i = at - a;
        let t = self.buf.slice(a, b);
        let n = t.len();
        let r = if let Some(p) = PROBE.get() {
            p(kind, t.as_ptr(), n, i)
        } else {
            let low = |c: u16| (0xdc00..0xe000).contains(&c);
            match kind {
                0 => { let mut k = i.saturating_sub(1); if k > 0 && low(t[k]) { k -= 1 } k }
                1 => { let mut k = (i + 1).min(n); if k < n && low(t[k]) { k += 1 } k }
                2 => { let mut k = i; while k > 0 && !word_unit(t[k - 1]) { k -= 1 } while k > 0 && word_unit(t[k - 1]) { k -= 1 } k }
                3 => { let mut k = i; while k < n && !word_unit(t[k]) { k += 1 } while k < n && word_unit(t[k]) { k += 1 } k }
                4 => { let mut k = i; while k > 0 && word_unit(t[k - 1]) { k -= 1 } k }
                _ => { let mut k = i; while k < n && word_unit(t[k]) { k += 1 } k }
            }
        };
        a + r.min(n)
    }
    pub fn step(&mut self, at: usize, forward: bool, word: bool) -> usize {
        let line = self.buf.line_of(at);
        if !forward && at == self.buf.line_start(line) {
            return at.saturating_sub(1);
        }
        if forward && at == self.buf.line_end(line) {
            return (at + 1).min(self.buf.len());
        }
        self.probe(forward as i32 + if word { 2 } else { 0 }, at)
    }
    pub fn word_at(&mut self, at: usize) -> (usize, usize) {
        (self.probe(4, at), self.probe(5, at))
    }

    // —— 输入 ——

    fn block_at(&self, at: usize) -> (usize, usize, Block) {
        let line = self.buf.line_of(at);
        (line, self.buf.line_start(line), self.blocks[line])
    }
    fn in_code(&self, at: usize) -> bool {
        let b = self.block_at(at).2;
        b.class == Class::Code
    }
    pub fn insert(&mut self, text: &[u16], typed: bool) {
        self.finish();
        if typed && text.len() == 1 && self.pair(text[0]) {
            return;
        }
        let kind = if typed && !text.contains(&NL) { Kind::Type } else { Kind::Other };
        self.each(kind, |_, s, _| (s.lo(), s.hi(), text.to_vec(), text.len()));
    }
    /// 括号与引号：有选区就包起来，代码里自动补全另一半。
    fn pair(&mut self, c: u16) -> bool {
        let Some(ch) = char::from_u32(c as u32) else { return false };
        let close = match ch {
            '(' => ')', '[' => ']', '{' => '}', '"' | '\'' | '`' => ch,
            '*' | '_' | '~' | '=' if self.markdown => ch,
            ')' | ']' | '}' => ch,
            _ => return false,
        };
        let opener = !matches!(ch, ')' | ']' | '}');
        let some = self.sels.iter().any(|s| !s.empty());
        if some {
            if !opener || self.sels.iter().any(|s| s.empty()) || self.sels.iter().any(|s| self.buf.line_of(s.lo()) != self.buf.line_of(s.hi())) {
                return false;
            }
            if matches!(ch, '*' | '_' | '~' | '=' | '`') && self.sels.iter().any(|s| self.in_code(s.head)) && ch != '`' {
                return false;
            }
            let mut edits = vec![];
            let mut out = vec![];
            for (i, s) in self.sels.iter().enumerate() {
                edits.push(Edit { a: s.lo(), b: s.lo(), text: vec![c] });
                edits.push(Edit { a: s.hi(), b: s.hi(), text: vec![close as u16] });
                out.push(Sel::new(s.anchor + 2 * i + 1, s.head + 2 * i + 1));
            }
            self.commit(edits, out, self.main, Kind::Other);
            return true;
        }
        if !self.sels.iter().all(|s| self.in_code(s.head)) {
            return false;
        }
        if (!opener || close == ch) && self.sels.iter().all(|s| self.buf.at(s.head) == Some(c)) {
            let out = self.sels.iter().map(|s| Sel::at(s.head + 1)).collect();
            self.set_sels(out, self.main);
            return true;
        }
        if !opener || matches!(ch, '*' | '_' | '~' | '=') {
            return false;
        }
        let clear = |x: Option<u16>| x.is_none_or(|x| !word_unit(x));
        let ok = self.sels.iter().all(|s| {
            clear(self.buf.at(s.head)) && (close != ch || s.head == 0 || clear(self.buf.at(s.head - 1)))
        });
        if !ok {
            return false;
        }
        self.each(Kind::Type, |_, s, _| (s.lo(), s.hi(), vec![c, close as u16], 1));
        true
    }
    pub fn paste(&mut self, text: &[u16]) {
        let parts: Vec<Vec<u16>> = text.split(|c| *c == NL).map(|p| p.to_vec()).collect();
        let trailing = parts.len() == self.sels.len() + 1 && parts.last().is_some_and(|p| p.is_empty());
        if self.sels.len() > 1 && (parts.len() == self.sels.len() || trailing) {
            self.each(Kind::Other, |_, s, i| (s.lo(), s.hi(), parts[i].clone(), parts[i].len()));
        } else {
            self.insert(text, false);
        }
    }
    /// 复制内容；没有选区时取整行。返回 (文字, 是否整行)。
    pub fn copy(&mut self) -> (Vec<u16>, bool) {
        let whole = self.sels.iter().all(|s| s.empty());
        let mut out = vec![];
        if whole {
            for (a, b) in self.groups() {
                out.extend(self.buf.copy(self.buf.line_start(a), self.buf.line_end(b)));
                out.push(NL);
            }
        } else {
            for s in self.sels.iter().filter(|s| !s.empty()) {
                if !out.is_empty() {
                    out.push(NL);
                }
                out.extend(self.buf.copy(s.lo(), s.hi()));
            }
        }
        (out, whole)
    }
    pub fn newline(&mut self, plain: bool) {
        self.finish();
        // 没闭合的代码块：回车时顺手补上结尾
        if self.sels.len() == 1 && self.sels[0].empty() && self.markdown && !plain {
            let at = self.sels[0].head;
            let (line, _, b) = self.block_at(at);
            if b.class == Class::FenceOpen && at == self.buf.line_end(line) && self.blocks.last().is_some_and(|x| x.out.mode == 1) {
                let head = self.buf.line_start(line);
                let t = self.buf.copy(head, head + b.content as usize);
                let mut text = vec![NL, NL];
                text.extend(&t);
                return self.commit(vec![Edit { a: at, b: at, text }], vec![Sel::at(at + 1)], 0, Kind::Other);
            }
        }
        self.each(Kind::Other, |e, s, _| {
            let (_, start, b) = e.block_at(s.lo());
            let col = s.lo() - start;
            let t = e.buf.copy(start, s.lo());
            let lead: Vec<u16> = t.iter().copied().take_while(|c| *c == 32 || *c == 9).collect();
            let mut text = vec![NL];
            if plain {
                return (s.lo(), s.hi(), text, 1);
            }
            let content = b.content as usize;
            if e.markdown && col >= content && content > 0 {
                let end = e.buf.line_end(e.buf.line_of(s.lo()));
                let bare = start + content == end || e.buf.copy(start + content, end).iter().all(|c| *c == 32);
                if b.class == Class::List {
                    if bare {
                        return (start + b.quote_end as usize, end, vec![], 0);
                    }
                    let mark: String = String::from_utf16_lossy(&t[b.marker as usize..content]);
                    text.extend(&t[..b.marker as usize]);
                    let m = if b.ordered {
                        let k = mark.bytes().take_while(|c| c.is_ascii_digit()).count();
                        format!("{}{} ", mark[..k].parse::<u64>().unwrap_or(0) + 1, &mark[k..k + 1])
                    } else {
                        format!("{} ", &mark[..1])
                    };
                    text.extend(m.encode_utf16());
                    if b.task > 0 {
                        text.extend("[ ] ".encode_utf16());
                    }
                    let n = text.len();
                    return (s.lo(), s.hi(), text, n);
                }
                if b.quote > 0 {
                    if b.class == Class::Blank {
                        return (start, end, vec![], 0);
                    }
                    text.extend(&t[..b.quote_end as usize]);
                }
            }
            if b.class == Class::Code || !e.markdown {
                let lead = if e.markdown { lead.clone() } else { lead };
                text.extend(&lead);
                if b.class == Class::Code {
                    let last = t.iter().rev().find(|c| **c != 32).copied().unwrap_or(0);
                    if matches!(last, 123 | 40 | 91) || last == 58 && lexer::label(b.out.lang) == "python" {
                        let unit: Vec<u16> = if lead.contains(&9) { vec![9] } else { vec![32; 4] };
                        let deep = [&text[..], &unit].concat();
                        let n = deep.len();
                        let closing = matches!((last, e.buf.at(s.hi())), (123, Some(125)) | (40, Some(41)) | (91, Some(93)));
                        let full = if closing { [&deep[..], &text].concat() } else { deep };
                        return (s.lo(), s.hi(), full, n);
                    }
                }
            } else if b.class == Class::Para && !lead.is_empty() && b.quote == 0 {
                text.extend(&lead);
            }
            let n = text.len();
            (s.lo(), s.hi(), text, n)
        });
    }
    pub fn backspace(&mut self, word: bool) {
        self.each(Kind::Erase, |e, s, _| {
            if !s.empty() {
                return (s.lo(), s.hi(), vec![], 0);
            }
            let p = s.head;
            let (_, start, b) = e.block_at(p);
            let col = p - start;
            // 紧贴列表、引用或标题符号时，一次删掉整个符号
            if e.markdown && !e.source && col > 0 && col == b.content as usize
                && (matches!(b.class, Class::List | Class::Heading) || b.quote > 0 && b.content == b.quote_end) {
                let from = if b.content > b.quote_end { start + b.marker as usize } else { start };
                return (from, p, vec![], 0);
            }
            if b.class == Class::Code && !word {
                let t = e.buf.copy(start, p);
                if col > 0 && t.iter().all(|c| *c == 32) {
                    return (p - ((col - 1) % 4 + 1), p, vec![], 0);
                }
                let pair = matches!((t.last(), e.buf.at(p)), (Some(40), Some(41)) | (Some(91), Some(93)) | (Some(123), Some(125)) | (Some(34), Some(34)) | (Some(39), Some(39)));
                if pair {
                    return (p - 1, p + 1, vec![], 0);
                }
            }
            (e.step(p, false, word), p, vec![], 0)
        });
    }
    pub fn delete(&mut self, word: bool) {
        self.each(Kind::Erase, |e, s, _| {
            if s.empty() { (s.head, e.step(s.head, true, word), vec![], 0) } else { (s.lo(), s.hi(), vec![], 0) }
        });
    }
    pub fn erase_to(&mut self, targets: &[usize]) {
        self.each(Kind::Erase, |_, s, i| {
            if !s.empty() {
                return (s.lo(), s.hi(), vec![], 0);
            }
            let t = targets.get(i).copied().unwrap_or(s.head);
            (t.min(s.head), t.max(s.head), vec![], 0)
        });
    }

    // —— 移动与选择 ——

    pub fn go(&mut self, forward: bool, word: bool, extend: bool) {
        self.finish();
        let sels = self.sels.clone();
        // 有选区时方向键只负责收拢，夹在中间的空光标原地不动；这样 ⇧⌘L 之后按 → 正好停在每行行末
        let collapse = !extend && !word && sels.iter().any(|s| !s.empty());
        let out = sels.into_iter().map(|s| {
            if collapse {
                return Sel::at(if forward { s.hi() } else { s.lo() });
            }
            let h = self.step(s.head, forward, word);
            Sel::new(if extend { s.anchor } else { h }, h)
        }).collect();
        self.set_sels(out, self.main);
    }
    /// 选区涉及的行，相邻的并成一组。
    pub fn groups(&self) -> Vec<(usize, usize)> {
        let mut out: Vec<(usize, usize)> = vec![];
        for s in &self.sels {
            let a = self.buf.line_of(s.lo());
            let mut b = self.buf.line_of(s.hi());
            if b > a && s.hi() == self.buf.line_start(b) {
                b -= 1;
            }
            match out.last_mut() {
                Some(l) if a <= l.1 + 1 => l.1 = l.1.max(b),
                _ => out.push((a, b)),
            }
        }
        out
    }
    /// 各行范围，不合并相邻组，整行移动时用来判断归属。
    pub fn split_lines(&mut self) {
        self.finish();
        let mut out = vec![];
        for s in &self.sels {
            let (a, mut b) = (self.buf.line_of(s.lo()), self.buf.line_of(s.hi()));
            if b > a && s.hi() == self.buf.line_start(b) {
                b -= 1;
            }
            for l in a..=b {
                out.push(Sel::new(s.lo().max(self.buf.line_start(l)), s.hi().min(self.buf.line_end(l))));
            }
        }
        let m = out.len() - 1;
        self.set_sels(out, m);
    }
    fn same(&self, needle: &[u16], i: usize, case: bool) -> bool {
        needle.iter().enumerate().all(|(k, c)| self.buf.at(i + k).is_some_and(|x| x == *c || !case && fold(x) == fold(*c)))
    }
    pub fn search(&mut self, needle: &[u16], case: bool, word: bool) -> Vec<(usize, usize)> {
        let m = needle.len();
        let n = self.buf.len();
        if m == 0 || m > n {
            return vec![];
        }
        let needle: Vec<u16> = if case { needle.to_vec() } else { needle.iter().map(|c| fold(*c)).collect() };
        let t = self.buf.all();
        let mut out = vec![];
        let mut i = 0;
        let up = if case || needle[0] > 127 { needle[0] } else { (needle[0] as u8).to_ascii_uppercase() as u16 };
        let slow = !case && needle[0] > 127;
        while i + m <= n {
            let c = t[i];
            if (c == needle[0] || c == up || slow && fold(c) == needle[0])
                && t[i..i + m].iter().zip(&needle).all(|(x, y)| x == y || !case && fold(*x) == *y)
                && (!word || (i == 0 || !word_unit(t[i - 1])) && (i + m == n || !word_unit(t[i + m])))
            {
                out.push((i, i + m));
                i += m;
            } else {
                i += 1;
            }
        }
        out
    }
    /// 空光标先选中所在的词。返回是否有变化。
    fn grow(&mut self) -> bool {
        if self.sels.iter().all(|s| !s.empty()) {
            return false;
        }
        let sels = self.sels.clone();
        let out = sels.into_iter().map(|s| {
            if s.empty() { let (a, b) = self.word_at(s.head); Sel::new(a, b) } else { s }
        }).collect();
        self.set_sels(out, self.main);
        true
    }
    /// 选中下一处相同内容；skip 时放弃当前这处。
    pub fn next_same(&mut self, skip: bool) {
        self.finish();
        if self.grow() {
            return;
        }
        let cur = self.sels[self.main];
        let needle = self.buf.copy(cur.lo(), cur.hi());
        let (n, m) = (self.buf.len(), needle.len());
        if m == 0 {
            return;
        }
        let taken = |p: usize| self.sels.iter().any(|s| s.lo() < p + m && p < s.hi());
        let hit = (cur.hi()..n.saturating_sub(m - 1)).chain(0..cur.lo()).find(|p| self.buf.at(*p) == Some(needle[0]) && self.same(&needle, *p, true) && !taken(*p));
        if let Some(p) = hit {
            let mut out = self.sels.clone();
            if skip {
                out.remove(self.main);
            }
            out.push(Sel::new(p, p + m));
            let k = out.len() - 1;
            self.set_sels(out, k);
        }
    }
    pub fn all_same(&mut self) {
        self.finish();
        self.grow();
        let cur = self.sels[self.main];
        let needle = self.buf.copy(cur.lo(), cur.hi());
        let hits = self.search(&needle, true, false);
        if !hits.is_empty() {
            let main = hits.iter().position(|h| h.0 >= cur.lo()).unwrap_or(0);
            self.set_sels(hits.into_iter().map(|(a, b)| Sel::new(a, b)).collect(), main);
        }
    }
    pub fn select_line(&mut self) {
        self.finish();
        let out = self.sels.iter().map(|s| {
            let b = self.buf.line_of(s.hi());
            Sel::new(self.buf.line_start(self.buf.line_of(s.lo())), if b + 1 < self.buf.lines() { self.buf.line_start(b + 1) } else { self.buf.len() })
        }).collect();
        self.set_sels(out, self.main);
    }
    pub fn single(&mut self) -> bool {
        self.finish();
        let s = self.sels[self.main];
        if self.sels.len() > 1 {
            self.set_sels(vec![s], 0);
            true
        } else if !s.empty() {
            self.set_sels(vec![Sel::at(s.head)], 0);
            true
        } else {
            false
        }
    }

    // —— 整行操作 ——

    pub fn move_lines(&mut self, down: bool) {
        self.finish();
        let groups = self.groups();
        if !down && groups[0].0 == 0 || down && groups[groups.len() - 1].1 + 1 >= self.buf.lines() {
            return;
        }
        let mut edits = vec![];
        let mut shift = vec![];
        for (a, b) in &groups {
            let body = self.buf.copy(self.buf.line_start(*a), self.buf.line_end(*b));
            let other = if down { b + 1 } else { a - 1 };
            let o = self.buf.copy(self.buf.line_start(other), self.buf.line_end(other));
            let d = o.len() as isize + 1;
            shift.push(if down { d } else { -d });
            let (lo, hi) = ((*a).min(other), (*b).max(other));
            let text = if down { [&o[..], &[NL], &body].concat() } else { [&body[..], &[NL], &o].concat() };
            edits.push(Edit { a: self.buf.line_start(lo), b: self.buf.line_end(hi), text });
        }
        let out = self.sels.iter().map(|s| {
            let l = self.buf.line_of(s.lo());
            let k = groups.iter().position(|g| l >= g.0 && l <= g.1).unwrap_or(0);
            let end = self.buf.len() as isize;
            let mv = |p: usize| (p as isize + shift[k]).clamp(0, end) as usize;
            Sel::new(mv(s.anchor), mv(s.head))
        }).collect();
        self.commit(edits, out, self.main, Kind::Other);
    }
    pub fn duplicate(&mut self) {
        self.finish();
        let mut edits: Vec<Edit> = vec![];
        let mut out = vec![];
        let mut delta = 0;
        let mut last: Option<(usize, usize)> = None;
        for s in self.sels.clone() {
            if s.empty() {
                let l = self.buf.line_of(s.head);
                let (a, b) = (self.buf.line_start(l), self.buf.line_end(l));
                if let Some((k, d)) = last {
                    if k == l {
                        out.push(Sel::at(s.head + d));
                        continue;
                    }
                }
                let mut t = vec![NL];
                t.extend(self.buf.copy(a, b));
                delta += t.len();
                last = Some((l, delta));
                out.push(Sel::at(s.head + delta));
                edits.push(Edit { a: b, b, text: t });
            } else {
                let t = self.buf.copy(s.lo(), s.hi());
                delta += t.len();
                out.push(Sel::new(s.anchor + delta, s.head + delta));
                edits.push(Edit { a: s.hi(), b: s.hi(), text: t });
            }
        }
        // 行尾插入点可能落在后面选区之后，保持升序
        if edits.windows(2).any(|w| w[1].a < w[0].b) {
            return;
        }
        self.commit(edits, out, self.main, Kind::Other);
    }
    pub fn delete_lines(&mut self) {
        self.finish();
        let edits: Vec<Edit> = self.groups().iter().map(|(a, b)| {
            let mut from = self.buf.line_start(*a);
            let to = if b + 1 < self.buf.lines() { self.buf.line_start(b + 1) } else { from = from.saturating_sub(1); self.buf.len() };
            edit(from, to, "")
        }).collect();
        let mut fixed: Vec<Edit> = vec![];
        for mut e in edits {
            if let Some(p) = fixed.last() {
                e.a = e.a.max(p.b);
            }
            fixed.push(e);
        }
        self.commit_mapped(fixed);
    }
    pub fn join(&mut self) {
        self.finish();
        let mut edits = vec![];
        for (a, b) in self.groups() {
            for l in a..b.max(a + 1) {
                if l + 1 >= self.buf.lines() {
                    break;
                }
                let end = self.buf.line_end(l);
                let mut next = self.buf.line_start(l + 1);
                while matches!(self.buf.at(next), Some(32 | 9)) {
                    next += 1;
                }
                let tight = end == 0 || self.buf.at(next).is_none_or(|c| c == NL || is_cjk(c)) || self.buf.at(end - 1).is_none_or(|c| c == NL || c == 32 || is_cjk(c));
                edits.push(edit(end, next, if tight { "" } else { " " }));
            }
        }
        self.commit_mapped(edits);
    }
    pub fn open_line(&mut self, above: bool) {
        self.finish();
        self.each(Kind::Other, |e, s, _| {
            let l = e.buf.line_of(s.head);
            let (a, b) = (e.buf.line_start(l), e.buf.line_end(l));
            let lead: Vec<u16> = e.buf.copy(a, b).into_iter().take_while(|c| *c == 32 || *c == 9).collect();
            let n = lead.len();
            if above { (a, a, [&lead[..], &[NL]].concat(), n) } else { (b, b, [&[NL][..], &lead].concat(), n + 1) }
        });
    }
    fn lines_touched(&self) -> Vec<usize> {
        self.groups().iter().flat_map(|(a, b)| *a..=*b).collect()
    }
    pub fn indent(&mut self, out: bool) {
        self.finish();
        let lines = self.lines_touched();
        let many = lines.len() > 1;
        let mut edits = vec![];
        for l in lines {
            let (a, e) = (self.buf.line_start(l), self.buf.line_end(l));
            let b = self.blocks[l];
            let at = if self.markdown { a + b.quote_end as usize } else { a };
            let t = self.buf.copy(at, e);
            let unit = if b.class == Class::List { if b.ordered { 3 } else { 2 } } else { 4 };
            if out {
                let k = if t.first() == Some(&9) { 1 } else { t.iter().take(unit).take_while(|c| **c == 32).count() };
                edits.push(edit(at, at + k, ""));
            } else if !(many && t.is_empty()) {
                edits.push(edit(at, at, if t.first() == Some(&9) { "\t" } else { &"    "[..unit] }));
            }
        }
        self.commit_mapped(edits.into_iter().filter(|e| e.a != e.b || !e.text.is_empty()).collect());
    }
    pub fn tab(&mut self, back: bool) {
        self.finish();
        if self.markdown && !self.source && self.sels.len() == 1 && self.table(self.buf.line_of(self.sels[0].head)) {
            return self.tab_cell(back);
        }
        let listy = self.sels.iter().any(|s| self.block_at(s.head).2.class == Class::List && self.markdown);
        let multi = self.sels.iter().any(|s| self.buf.line_of(s.lo()) != self.buf.line_of(s.hi()));
        if back || listy || multi {
            return self.indent(back);
        }
        self.each(Kind::Type, |e, s, _| {
            let (_, start, _) = e.block_at(s.lo());
            let t = e.buf.copy(start, s.lo());
            if t.contains(&9) {
                return (s.lo(), s.hi(), vec![9], 1);
            }
            let k = 4 - t.len() % 4;
            (s.lo(), s.hi(), vec![32; k], k)
        });
    }
    fn tab_cell(&mut self, back: bool) {
        let at = self.sels[0].head;
        let line = self.buf.line_of(at);
        let Some((a, b)) = self.table_range(line) else { return };
        let mut spots = vec![];
        for l in a..=b {
            if self.blocks[l].class != Class::TableDelim {
                let s = self.buf.line_start(l);
                let t = self.buf.copy(s, self.buf.line_end(l));
                spots.extend(md::cells(&t).into_iter().map(|(x, y)| (s + x, s + y)));
            }
        }
        let next = if back { spots.iter().rev().find(|c| c.1 < at) } else { spots.iter().find(|c| c.0 > at) };
        if let Some(c) = next {
            self.set_sels(vec![Sel::new(c.0, c.1)], 0);
        } else if !back {
            // 最后一格再按 Tab：补一行
            let end = self.buf.line_end(b);
            let s = self.buf.line_start(a);
            let cols = md::cells(&self.buf.copy(s, self.buf.line_end(a))).len();
            let row = format!("\n|{}", "  |".repeat(cols));
            self.commit(vec![edit(end, end, &row)], vec![Sel::at(end + 3)], 0, Kind::Other);
        }
    }
    pub fn comment(&mut self) {
        self.finish();
        let lines: Vec<usize> = self.lines_touched();
        let Some(mark) = lines.iter().find_map(|l| lexer::comment(self.blocks[*l].out.lang)) else { return };
        let mk: Vec<u16> = mark.encode_utf16().collect();
        let mut info = vec![];
        for l in lines {
            let a = self.buf.line_start(l);
            let t = self.buf.copy(a, self.buf.line_end(l));
            let lead = t.iter().take_while(|c| **c == 32 || **c == 9).count();
            if lead < t.len() {
                let on = t[lead..].starts_with(&mk);
                let sp = on && t.get(lead + mk.len()) == Some(&32);
                info.push((a, lead, on, sp));
            }
        }
        let all = info.iter().all(|i| i.2);
        let min = info.iter().map(|i| i.1).min().unwrap_or(0);
        let edits = info.iter().map(|(a, lead, _, sp)| {
            if all { edit(a + lead, a + lead + mk.len() + *sp as usize, "") } else { edit(a + min, a + min, &format!("{mark} ")) }
        }).collect();
        self.commit_mapped(edits);
    }

    // —— Markdown 格式 ——

    pub fn wrap(&mut self, mark: &str) {
        self.finish();
        let m: Vec<u16> = mark.encode_utf16().collect();
        let k = m.len();
        let mut edits: Vec<Edit> = vec![];
        let mut out = vec![];
        let mut delta = 0isize;
        for s in self.sels.clone() {
            let (mut a, mut b) = (s.lo(), s.hi());
            if s.empty() {
                (a, b) = self.word_at(a);
            }
            let l = self.buf.line_of(a);
            if self.buf.line_of(b) != l {
                b = self.buf.line_end(l); // 强调不跨行
            }
            while b > a && self.buf.at(b - 1) == Some(32) {
                b -= 1;
            }
            let t = self.buf.copy(a.saturating_sub(k + 1), a);
            let u = self.buf.copy(b, b + k + 1);
            let near = t.ends_with(&m) && u.starts_with(&m);
            // 单星号不能把 ** 拆成一半
            let double = k == 1 && t.len() == 2 && u.len() == 2 && t[0] == m[0] && u[1] == m[0];
            let inner = self.buf.copy(a, b);
            let sh = |p: usize, d: isize| (p as isize + d) as usize;
            if near && !double && b >= a {
                edits.push(edit(a - k, a, ""));
                edits.push(edit(b, b + k, ""));
                out.push(Sel::new(sh(a, delta - k as isize), sh(b, delta - k as isize)));
                delta -= 2 * k as isize;
            } else if inner.len() > 2 * k && inner.starts_with(&m) && inner.ends_with(&m) {
                edits.push(edit(a, a + k, ""));
                edits.push(edit(b - k, b, ""));
                out.push(Sel::new(sh(a, delta), sh(b, delta - 2 * k as isize)));
                delta -= 2 * k as isize;
            } else {
                edits.push(edit(a, a, mark));
                edits.push(edit(b, b, mark));
                out.push(Sel::new(sh(a, delta + k as isize), sh(b, delta + k as isize)));
                delta += 2 * k as isize;
            }
        }
        if edits.windows(2).any(|w| w[1].a < w[0].b) {
            return;
        }
        self.commit(edits, out, self.main, Kind::Other);
    }
    pub fn link(&mut self, url: &[u16]) {
        self.each(Kind::Other, |e, s, _| {
            let mut t = vec![91];
            t.extend(e.buf.copy(s.lo(), s.hi()));
            let text = t.len();
            t.extend([93, 40]);
            t.extend(url);
            t.push(41);
            let at = if s.empty() { 1 } else if url.is_empty() { text + 2 } else { t.len() };
            (s.lo(), s.hi(), t, at)
        });
    }
    /// 改写行首符号。kind：0–6 标题，7 引用，8 无序，9 有序，10 任务。
    pub fn prefix(&mut self, kind: i32) {
        self.finish();
        let lines = self.lines_touched();
        let has = |b: &Block| match kind {
            0 => false,
            1..=6 => b.class == Class::Heading && b.level as i32 == kind,
            7 => b.quote > 0,
            8 => b.class == Class::List && !b.ordered && b.task == 0,
            9 => b.class == Class::List && b.ordered,
            _ => b.class == Class::List && b.task > 0,
        };
        let on = lines.iter().all(|l| has(&self.blocks[*l]));
        let many = lines.len() > 1;
        let mut edits = vec![];
        let mut n = 0;
        for l in lines {
            let a = self.buf.line_start(l);
            let b = self.blocks[l];
            if many && b.class == Class::Blank && b.quote == 0 {
                continue;
            }
            if matches!(b.class, Class::Code | Class::FenceOpen | Class::FenceClose | Class::Front) || self.table(l) {
                continue;
            }
            n += 1;
            if kind == 7 {
                edits.push(if on { edit(a, a + b.quote_end as usize, "") } else { edit(a, a, "> ") });
                continue;
            }
            let mark = matches!(b.class, Class::List | Class::Heading);
            let from = a + if kind <= 6 { b.quote_end } else { b.marker } as usize;
            let to = if mark { a + b.content as usize } else { from };
            let text = if on || kind == 0 { String::new() } else {
                match kind {
                    1..=6 => format!("{} ", "#".repeat(kind as usize)),
                    8 => "- ".into(),
                    9 => format!("{n}. "),
                    _ => "- [ ] ".into(),
                }
            };
            edits.push(edit(from, to.max(from), &text));
        }
        self.commit_mapped(edits);
    }
    pub fn toggle_task(&mut self, line: usize) {
        self.finish();
        let Some(b) = self.blocks.get(line).copied() else { return };
        if b.task == 0 {
            return;
        }
        let a = self.buf.line_start(line);
        let t = self.buf.copy(a, a + b.content as usize);
        if let Some(i) = t.iter().rposition(|c| *c == 93) {
            let e = edit(a + i - 1, a + i, if b.task == 1 { "x" } else { " " });
            self.commit(vec![e], self.sels.clone(), self.main, Kind::Other);
        }
    }
    pub fn fence(&mut self) {
        self.finish();
        let (a, b) = self.groups()[0];
        let (s, e) = (self.buf.line_start(a), self.buf.line_end(b));
        self.commit(vec![edit(s, s, "```\n"), edit(e, e, "\n```")], vec![Sel::at(s + 3)], 0, Kind::Other);
    }

    // —— 查找替换 ——

    pub fn replace_all(&mut self, text: &[u16]) -> usize {
        self.finish();
        let edits: Vec<Edit> = self.matches.iter().map(|(a, b)| Edit { a: *a, b: *b, text: text.to_vec() }).collect();
        let n = edits.len();
        if n > 0 {
            let p = Self::mapped(&edits, self.sels[self.main].head, true);
            self.commit(edits, vec![Sel::at(p)], 0, Kind::Other);
            self.matches.clear();
        }
        n
    }

    // —— 供界面读取 ——

    fn heads_in(&self, a: usize, b: usize) -> &[usize] {
        let i = self.reveal.partition_point(|h| *h < a);
        let j = self.reveal.partition_point(|h| *h <= b);
        &self.reveal[i..j]
    }
    /// 光标对这一行显示的影响。没有光标时是 0，此时不必重新排版。
    pub fn line_key(&mut self, line: usize) -> u64 {
        let (a, b) = (self.buf.line_start(line), self.buf.line_end(line));
        if self.source || !self.markdown || self.heads_in(a, b).is_empty() {
            return 0;
        }
        self.read(line)
    }
    /// 解析一行，结果放进 text、runs、links，返回 line_key。
    pub fn read(&mut self, line: usize) -> u64 {
        let line = line.min(self.buf.lines() - 1);
        let (a, b) = (self.buf.line_start(line), self.buf.line_end(line));
        self.text.clear();
        let t = self.buf.copy(a, b);
        self.text.extend(&t);
        self.runs.clear();
        self.links.clear();
        let n = t.len();
        let bl = self.blocks[line];
        let heads: Vec<usize> = self.heads_in(a, b).iter().map(|h| h - a).collect();
        let mut key = 0u64;
        if !heads.is_empty() {
            key = 1 | (heads.iter().any(|h| *h < bl.content as usize) as u64) << 1;
        }
        if n > 20000 {
            self.runs.push(Run { start: 0, end: n as u32, style: 0 });
            return key;
        }
        self.inline.reset(n);
        if bl.class == Class::Code {
            let from = if self.markdown { bl.quote_end as usize } else { 0 };
            let prev = if line == 0 { State::default() } else { self.blocks[line - 1].out };
            let lang = if self.markdown { prev.lang } else { self.lang };
            let mut toks = vec![];
            lexer::line(lang, &t[from.min(n)..], prev.lex, &mut toks);
            for (x, y, k) in toks {
                for s in &mut self.inline.style[from + x..from + y] {
                    *s = (k as u32) << md::TOKEN_SHIFT;
                }
            }
        } else if self.markdown {
            let c = (bl.content as usize).min(n);
            if c > 0 {
                self.inline.syntax(0, c, (usize::MAX >> 40, usize::MAX >> 40)); // 行首符号由界面单独排
            }
            match bl.class {
                Class::Para | Class::Heading | Class::List | Class::Image => self.inline.parse(&t, c, n),
                Class::TableHead | Class::TableRow => {
                    for s in &mut self.inline.style {
                        *s |= md::SYNTAX;
                    }
                    for (x, y) in md::cells(&t) {
                        for s in &mut self.inline.style[x..y] {
                            *s = 0;
                        }
                        self.inline.parse(&t, x, y);
                    }
                }
                Class::Blank => {}
                _ => {
                    for s in &mut self.inline.style {
                        *s |= md::SYNTAX;
                    }
                }
            }
            if !self.source {
                let mut last = (u32::MAX, u32::MAX, false);
                for i in c..n {
                    if self.inline.style[i] & md::SYNTAX == 0 {
                        continue;
                    }
                    let g = self.inline.group[i];
                    if g == (0, 0) {
                        continue;
                    }
                    if (g.0, g.1) != (last.0, last.1) {
                        let open = heads.iter().any(|h| *h >= g.0 as usize && *h <= g.1 as usize);
                        last = (g.0, g.1, open);
                        if open {
                            key = key.wrapping_mul(1_000_003).wrapping_add(g.0 as u64 * 131 + g.1 as u64 + 7) | 1;
                        }
                    }
                    if !last.2 {
                        self.inline.style[i] |= md::HIDE;
                    }
                }
            }
            self.links.extend(self.inline.links.iter().map(|l| [l.0 as u32, l.1 as u32, l.2 as u32, l.3 as u32]));
        }
        let mut i = 0;
        while i < n {
            let s = self.inline.style[i];
            let mut j = i + 1;
            while j < n && self.inline.style[j] == s {
                j += 1;
            }
            self.runs.push(Run { start: i as u32, end: j as u32, style: s });
            i = j;
        }
        key
    }
    /// 字数：中文按字，西文按词。返回 (字数, 去掉空白的字符数)。
    pub fn count(&mut self) -> (usize, usize) {
        let (mut words, mut chars, mut inside) = (0, 0, false);
        for c in self.buf.all() {
            let low = (0xdc00..0xe000).contains(c);
            if *c > 32 && *c != 0x3000 && !low {
                chars += 1;
            }
            if matches!(*c, 0x3040..=0x9fff | 0xac00..=0xd7af | 0xf900..=0xfaff | 0xd840..=0xdbff) {
                words += 1;
                inside = false;
            } else if word_unit(*c) && *c < 0x2000 {
                words += !inside as usize;
                inside = true;
            } else if !low {
                inside = false;
            }
        }
        (words, chars)
    }
}
