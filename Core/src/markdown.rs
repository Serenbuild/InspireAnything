//! Markdown 解析。块级逐行推进，只在行间传一个小状态，改一行通常只需重算一两行；
//! 行内语法在需要显示某一行时才解析。

use crate::lexer::{self, Lex};

// 行内样式位
pub const BOLD: u32 = 1;
pub const ITALIC: u32 = 2;
pub const STRIKE: u32 = 4;
pub const CODE: u32 = 8;
pub const LINK: u32 = 16;
pub const MARK: u32 = 32;
pub const SYNTAX: u32 = 64; // 语法符号
pub const HIDE: u32 = 128; // 光标不在附近，收起来
pub const URL: u32 = 256;
pub const IMAGE: u32 = 512;
pub const TOKEN_SHIFT: u32 = 16; // 代码类别放在 16 位以上

#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
#[repr(u8)]
pub enum Class {
    #[default]
    Para = 0,
    Blank,
    Heading,
    FenceOpen,
    FenceClose,
    Code,
    List,
    Rule,
    TableHead,
    TableDelim,
    TableRow,
    Front,
    Image,
}

#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
pub struct State {
    pub mode: u8, // 0 普通 1 代码块 2 表头之后 3 表格内 4 文首信息
    fence: u8,
    fence_len: u8,
    pub lang: u8,
    quote: u8,
    pub lex: Lex,
    stack: [u8; 6],
    depth: u8,
}

/// 一行的块级信息。偏移都相对行首。
#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
pub struct Block {
    pub class: Class,
    pub quote: u8,
    pub level: u8,   // 标题级别，或列表缩进层数
    pub ordered: bool,
    pub task: u8,    // 0 无 1 未完成 2 已完成
    pub quote_end: u16,
    pub marker: u16, // 列表符号或 # 的起点
    pub content: u16,
    pub out: State,
}

const fn c(x: u8) -> u16 {
    x as u16
}
fn space(x: u16) -> bool {
    x == 32 || x == 9
}
fn trim_end(t: &[u16]) -> usize {
    t.iter().rposition(|x| !space(*x)).map_or(0, |i| i + 1)
}

/// 表格单元格的范围（去掉首尾空白和两侧竖线）。
pub fn cells(t: &[u16]) -> Vec<(usize, usize)> {
    let end = trim_end(t);
    let mut a = t.iter().position(|x| !space(*x)).unwrap_or(0);
    if a < end && t[a] == c(b'|') {
        a += 1;
    }
    let mut out = vec![];
    let mut i = a;
    let mut code = false;
    let push = |mut s: usize, mut e: usize, out: &mut Vec<(usize, usize)>| {
        let from = s;
        while s < e && space(t[s]) {
            s += 1;
        }
        if s == e {
            s = e.min(from + 1); // 空格子：光标停在一个空格之后，填完两边都有空格
            e = s;
        }
        while e > s && space(t[e - 1]) {
            e -= 1;
        }
        out.push((s, e));
    };
    while i < end {
        if t[i] == c(b'\\') {
            i += 2;
            continue;
        }
        if t[i] == c(b'`') {
            code = !code;
        } else if t[i] == c(b'|') && !code {
            push(a, i, &mut out);
            a = i + 1;
        }
        i += 1;
    }
    if a < end || out.is_empty() {
        push(a, end.max(a), &mut out);
    }
    out
}
fn delimiter(t: &[u16]) -> Option<usize> {
    if !t.contains(&c(b'-')) || !t.iter().all(|x| space(*x) || matches!(*x, 45 | 58 | 124)) {
        return None;
    }
    let cs = cells(t);
    cs.iter().all(|(a, b)| t[*a..*b].contains(&45)).then_some(cs.len())
}
/// 每列对齐方式：0 左 1 中 2 右。
pub fn aligns(t: &[u16]) -> Vec<u8> {
    cells(t).iter().map(|(a, b)| {
        let (l, r) = (t.get(*a) == Some(&58), *b > *a && t[*b - 1] == 58);
        if l && r { 1 } else if r { 2 } else { 0 }
    }).collect()
}

pub fn block(t: &[u16], prev: State, first: bool, next: Option<&[u16]>) -> Block {
    let mut st = prev;
    let mut b = Block::default();
    let n = t.len();
    let done = |mut b: Block, st: State| {
        b.out = st;
        b
    };
    let dashes = |t: &[u16]| trim_end(t) == 3 && t[..3] == [45, 45, 45];
    if prev.mode == 4 {
        b.class = Class::Front;
        if dashes(t) {
            st = State::default();
        }
        return done(b, st);
    }
    if first && dashes(t) && next.is_some_and(|x| x.contains(&58)) {
        b.class = Class::Front;
        st.mode = 4;
        return done(b, st);
    }
    // 引用符号
    let mut i = 0;
    let limit = if prev.mode == 1 { prev.quote } else { 32 };
    while b.quote < limit {
        let mut k = i;
        while k < n && k - i < 3 && t[k] == 32 {
            k += 1;
        }
        if k < n && t[k] == c(b'>') {
            i = k + 1;
            if i < n && t[i] == 32 {
                i += 1;
            }
            b.quote += 1;
        } else {
            break;
        }
    }
    b.quote_end = i.min(65535) as u16;
    b.marker = b.quote_end;
    b.content = b.quote_end;
    if prev.mode == 1 && b.quote == prev.quote {
        let a = i + t[i..].iter().take_while(|x| space(**x)).count();
        let run = t[a..].iter().take_while(|x| **x == prev.fence as u16).count();
        if run >= prev.fence_len as usize && trim_end(t) == a + run {
            b.class = Class::FenceClose;
            st.mode = 0;
            st.lex = Lex::default();
            st.lang = 0;
            st.quote = 0;
            return done(b, st);
        }
        b.class = Class::Code;
        st.lex = lexer::line(prev.lang, &t[i..], prev.lex, &mut vec![]);
        return done(b, st);
    }
    if prev.mode == 1 {
        st = State::default(); // 引用结束，里面的代码块也随之结束
    }
    let mut a = i;
    let mut col = 0usize;
    while a < n && space(t[a]) {
        col += if t[a] == 9 { 4 - col % 4 } else { 1 };
        a += 1;
    }
    if a == n {
        b.class = Class::Blank;
        st.mode = 0;
        return done(b, st);
    }
    b.marker = a.min(65535) as u16;
    b.content = b.marker;
    if prev.mode == 2 {
        b.class = Class::TableDelim;
        st.mode = 3;
        return done(b, st);
    }
    if prev.mode == 3 && t.contains(&c(b'|')) {
        b.class = Class::TableRow;
        return done(b, st);
    }
    st.mode = 0;
    // 列表里的缩进层级
    let settle = |st: &mut State, col: usize| {
        while st.depth > 0 && col < st.stack[st.depth as usize - 1] as usize {
            st.depth -= 1;
            st.stack[st.depth as usize] = 0;
        }
        st.depth
    };
    let ch = t[a];
    if ch == c(b'`') || ch == c(b'~') {
        let run = t[a..].iter().take_while(|x| **x == ch).count();
        if run >= 3 && !(ch == c(b'`') && t[a + run..].contains(&ch)) {
            let info = String::from_utf16_lossy(&t[a + run..]);
            let word = info.trim().split(|x: char| x.is_whitespace() || x == '{' || x == ',').next().unwrap_or("").to_string();
            b.level = settle(&mut st, col);
            b.class = Class::FenceOpen;
            b.content = (a + run).min(65535) as u16;
            st.mode = 1;
            st.fence = ch as u8;
            st.fence_len = run.min(255) as u8;
            st.lang = lexer::find(&word);
            st.quote = b.quote;
            st.lex = Lex::default();
            return done(b, st);
        }
    }
    if ch == c(b'#') {
        let run = t[a..].iter().take_while(|x| **x == ch).count();
        if run <= 6 && (a + run == n || space(t[a + run])) {
            b.class = Class::Heading;
            b.level = run as u8;
            b.content = (a + run + t[a + run..].iter().take_while(|x| space(**x)).count()).min(65535) as u16;
            st.depth = 0;
            st.stack = [0; 6];
            return done(b, st);
        }
    }
    if matches!(ch, 42 | 45 | 95) {
        let marks = t[a..].iter().filter(|x| **x == ch).count();
        if marks >= 3 && t[a..].iter().all(|x| *x == ch || space(*x)) {
            b.class = Class::Rule;
            st.depth = 0;
            st.stack = [0; 6];
            return done(b, st);
        }
    }
    let digits = t[a..].iter().take_while(|x| (48..58).contains(*x)).count();
    let m = if matches!(ch, 42 | 43 | 45) { 1 }
        else if (1..=9).contains(&digits) && matches!(t.get(a + digits), Some(46 | 41)) { digits + 1 }
        else { 0 };
    if m > 0 && t.get(a + m).is_some_and(|x| space(*x)) {
        b.class = Class::List;
        b.ordered = m > 1;
        b.level = settle(&mut st, col);
        if (st.depth as usize) < 6 {
            st.stack[st.depth as usize] = (col + 2).min(255) as u8;
            st.depth += 1;
        }
        let mut k = a + m + 1;
        if k + 2 < n && t[k] == c(b'[') && t[k + 2] == c(b']') && matches!(t[k + 1], 32 | 120 | 88)
            && t.get(k + 3).is_none_or(|x| space(*x)) {
            b.task = if t[k + 1] == 32 { 1 } else { 2 };
            k = (k + 4).min(n);
        }
        b.content = k.min(65535) as u16;
        return done(b, st);
    }
    b.level = settle(&mut st, col);
    if t.contains(&c(b'|')) && next.and_then(delimiter).is_some_and(|k| k == cells(t).len()) {
        b.class = Class::TableHead;
        st.mode = 2;
        return done(b, st);
    }
    if ch == c(b'!') && t.get(a + 1) == Some(&c(b'[')) {
        if let Some(l) = link(t, a + 1, n) {
            if l.end == trim_end(t) {
                b.class = Class::Image;
            }
        }
    }
    done(b, st)
}

pub struct Link {
    close: usize, // ] 的位置
    pub url: (usize, usize),
    end: usize, // ) 之后
}

/// 从 [ 开始识别 [文字](地址)。
fn link(t: &[u16], open: usize, end: usize) -> Option<Link> {
    let stop = end.min(open + 4000);
    let (mut i, mut depth) = (open, 0);
    let close = loop {
        if i >= stop {
            return None;
        }
        match t[i] {
            92 => i += 1,
            91 => depth += 1,
            93 => {
                depth -= 1;
                if depth == 0 {
                    break i;
                }
            }
            _ => {}
        }
        i += 1;
    };
    if t.get(close + 1) != Some(&40) || close + 1 >= end {
        return None;
    }
    let (mut i, mut depth) = (close + 1, 0);
    while i < stop {
        match t[i] {
            92 => i += 1,
            40 => depth += 1,
            41 => {
                depth -= 1;
                if depth == 0 {
                    let mut a = close + 2;
                    let mut b = i;
                    while a < b && space(t[a]) {
                        a += 1;
                    }
                    // 去掉标题："..."
                    if let Some(q) = (a..b).find(|k| space(t[*k]) && matches!(t.get(k + 1), Some(34 | 39))) {
                        b = q;
                    }
                    while b > a && space(t[b - 1]) {
                        b -= 1;
                    }
                    if b > a + 1 && t[a] == c(b'<') && t[b - 1] == c(b'>') {
                        a += 1;
                        b -= 1;
                    }
                    return Some(Link { close, url: (a, b), end: i + 1 });
                }
            }
            _ => {}
        }
        i += 1;
    }
    None
}

#[derive(Default)]
pub struct Inline {
    pub style: Vec<u32>,
    pub group: Vec<(u32, u32)>, // 语法符号所属元素的范围
    pub links: Vec<(usize, usize, usize, usize)>, // 元素范围和地址范围
}

struct Delim {
    ch: u16,
    at: usize,
    n: usize,
    open: bool,
    close: bool,
}

fn cjk(x: u16) -> bool {
    matches!(x, 0x2e80..=0x2fff | 0x3040..=0x9fff | 0xac00..=0xd7af | 0xf900..=0xfaff | 0xd840..=0xdfff)
}
fn punct(x: u16) -> bool {
    x < 128 && (x as u8).is_ascii_punctuation()
        || matches!(x, 0xa1..=0xbf | 0x2010..=0x2027 | 0x2030..=0x205e | 0x3001..=0x3003 | 0x3008..=0x3011 | 0x3014..=0x301f | 0xff01..=0xff0f | 0xff1a..=0xff20 | 0xff3b..=0xff40 | 0xff5b..=0xff65)
}

impl Inline {
    pub fn reset(&mut self, n: usize) {
        self.style.clear();
        self.style.resize(n, 0);
        self.group.clear();
        self.group.resize(n, (0, 0));
        self.links.clear();
    }
    fn add(&mut self, a: usize, b: usize, s: u32) {
        for x in &mut self.style[a..b] {
            *x |= s;
        }
    }
    pub fn syntax(&mut self, a: usize, b: usize, g: (usize, usize)) {
        self.add(a, b, SYNTAX);
        for x in &mut self.group[a..b] {
            *x = (g.0 as u32, g.1 as u32);
        }
    }
    pub fn parse(&mut self, t: &[u16], a: usize, end: usize) {
        let mut ds: Vec<Delim> = vec![];
        let mut i = a;
        while i < end {
            let x = t[i];
            match x {
                92 if i + 1 < end && t[i + 1] < 128 && (t[i + 1] as u8).is_ascii_punctuation() => {
                    self.syntax(i, i + 1, (i, i + 2));
                    i += 2;
                }
                96 => {
                    let run = t[i..end].iter().take_while(|c| **c == 96).count();
                    let mut k = i + run;
                    let mut hit = None;
                    while k < end.min(i + 8000) {
                        if t[k] == 96 {
                            let r = t[k..end].iter().take_while(|c| **c == 96).count();
                            if r == run {
                                hit = Some(k);
                                break;
                            }
                            k += r;
                        } else {
                            k += 1;
                        }
                    }
                    if let Some(k) = hit {
                        self.add(i + run, k, CODE);
                        self.syntax(i, i + run, (i, k + run));
                        self.syntax(k, k + run, (i, k + run));
                        i = k + run;
                    } else {
                        i += run;
                    }
                }
                33 | 91 => {
                    let image = x == 33;
                    if image && t.get(i + 1) != Some(&91) {
                        i += 1;
                        continue;
                    }
                    let open = i + image as usize;
                    if let Some(l) = link(t, open, end) {
                        let g = (i, l.end);
                        self.add(open + 1, l.close, LINK | if image { IMAGE } else { 0 });
                        self.parse(t, open + 1, l.close);
                        self.syntax(i, open + 1, g);
                        self.syntax(l.close, l.end, g);
                        self.add(l.url.0, l.url.1, URL);
                        self.links.push((i, l.end, l.url.0, l.url.1));
                        i = l.end;
                    } else {
                        i = open + 1;
                    }
                }
                104 | 60 if starts(t, i + (x == 60) as usize, end, "http://") || starts(t, i + (x == 60) as usize, end, "https://") => {
                    let s = i + (x == 60) as usize;
                    let mut k = s;
                    while k < end && t[k] > 32 && t[k] < 0x2e80 && !matches!(t[k], 60 | 62 | 34 | 96 | 124) {
                        k += 1;
                    }
                    if x == 104 {
                        while k > s && matches!(t[k - 1], 46 | 44 | 59 | 58 | 33 | 63 | 41 | 42 | 95 | 126) {
                            k -= 1;
                        }
                    }
                    self.add(s, k, LINK);
                    self.links.push((i, k, s, k));
                    if x == 60 && t.get(k) == Some(&62) {
                        self.syntax(i, i + 1, (i, k + 1));
                        self.syntax(k, k + 1, (i, k + 1));
                        k += 1;
                    }
                    i = k.max(i + 1);
                }
                42 | 95 | 126 | 61 => {
                    let run = t[i..end].iter().take_while(|c| **c == x).count();
                    let before = if i > a { t[i - 1] } else { 32 };
                    let after = if i + run < end { t[i + run] } else { 32 };
                    let ws = |x: u16| space(x) || x == 0x3000 || x == 0xa0;
                    // 中文紧贴标点时也允许开合，否则「**重点。**后文」会失效
                    let left = !ws(after) && (!punct(after) || ws(before) || punct(before) || cjk(before));
                    let right = !ws(before) && (!punct(before) || ws(after) || punct(after) || cjk(after));
                    let (open, close) = if x == 95 {
                        (left && (!right || punct(before)), right && (!left || punct(after)))
                    } else {
                        (left, right)
                    };
                    if matches!(x, 42 | 95) || run == 2 {
                        ds.push(Delim { ch: x, at: i, n: run, open, close });
                    }
                    i += run;
                }
                _ => i += 1,
            }
        }
        let mut k = 0;
        while k < ds.len() {
            if !ds[k].close || ds[k].n == 0 {
                k += 1;
                continue;
            }
            let Some(o) = (0..k).rev().find(|o| ds[*o].ch == ds[k].ch && ds[*o].open && ds[*o].n > 0) else {
                k += 1;
                continue;
            };
            let use_n = if ds[o].n >= 2 && ds[k].n >= 2 { 2 } else { 1 };
            let oa = ds[o].at + ds[o].n - use_n;
            let cb = ds[k].at + use_n;
            let style = match (ds[k].ch, use_n) {
                (126, _) => STRIKE,
                (61, _) => MARK,
                (_, 2) => BOLD,
                _ => ITALIC,
            };
            if oa + use_n < ds[k].at {
                self.add(oa + use_n, ds[k].at, style);
                self.syntax(oa, oa + use_n, (oa, cb));
                self.syntax(ds[k].at, cb, (oa, cb));
            }
            ds[o].n -= use_n;
            ds[k].n -= use_n;
            ds[k].at += use_n;
            for d in &mut ds[o + 1..k] {
                d.n = 0;
            }
            if ds[k].n == 0 {
                k += 1;
            }
        }
    }
}
fn starts(t: &[u16], i: usize, end: usize, s: &str) -> bool {
    i + s.len() < end && s.bytes().enumerate().all(|(k, b)| t[i + k] == b as u16)
}
