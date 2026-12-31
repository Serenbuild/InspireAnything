//! 文本缓冲：UTF-16 间隙缓冲加行首索引。用 UTF-16 是为了和 AppKit、CoreText 的偏移一一对应。

pub const NL: u16 = 10;

pub struct Buffer {
    data: Vec<u16>,
    gap: usize,
    gap_len: usize,
    starts: Vec<usize>,
}

/// 一次替换影响的行：第 line 行被改写，其后去掉 removed 行，新增 added 行。
pub struct Splice {
    pub line: usize,
    pub removed: usize,
    pub added: usize,
}

impl Buffer {
    pub fn new(text: Vec<u16>) -> Self {
        let mut starts = vec![0];
        starts.extend(text.iter().enumerate().filter(|(_, c)| **c == NL).map(|(i, _)| i + 1));
        let gap = text.len();
        Buffer { data: text, gap, gap_len: 0, starts }
    }
    pub fn len(&self) -> usize {
        self.data.len() - self.gap_len
    }
    pub fn lines(&self) -> usize {
        self.starts.len()
    }
    pub fn line_start(&self, line: usize) -> usize {
        self.starts[line.min(self.starts.len() - 1)]
    }
    /// 行尾，不含换行符。
    pub fn line_end(&self, line: usize) -> usize {
        if line + 1 < self.starts.len() { self.starts[line + 1] - 1 } else { self.len() }
    }
    pub fn line_of(&self, at: usize) -> usize {
        self.starts.partition_point(|s| *s <= at) - 1
    }
    pub fn at(&self, i: usize) -> Option<u16> {
        if i >= self.len() {
            None
        } else {
            Some(self.data[if i < self.gap { i } else { i + self.gap_len }])
        }
    }
    fn move_gap(&mut self, to: usize) {
        if to == self.gap {
            return;
        }
        if self.gap_len > 0 {
            if to < self.gap {
                self.data.copy_within(to..self.gap, to + self.gap_len);
            } else {
                self.data.copy_within(self.gap + self.gap_len..to + self.gap_len, self.gap);
            }
        }
        self.gap = to;
    }
    /// 连续切片。间隙正好落在中间时先挪开。
    pub fn slice(&mut self, a: usize, b: usize) -> &[u16] {
        let b = b.min(self.len());
        let a = a.min(b);
        if a < self.gap && self.gap < b {
            // 挪到较近的一端
            let to = if self.gap - a < b - self.gap { a } else { b };
            self.move_gap(to);
        }
        if b <= self.gap { &self.data[a..b] } else { &self.data[a + self.gap_len..b + self.gap_len] }
    }
    pub fn all(&mut self) -> &[u16] {
        let n = self.len();
        self.slice(0, n)
    }
    pub fn copy(&self, a: usize, b: usize) -> Vec<u16> {
        let b = b.min(self.len());
        let a = a.min(b);
        let mut out = Vec::with_capacity(b - a);
        if a < self.gap {
            out.extend_from_slice(&self.data[a..b.min(self.gap)]);
        }
        if b > self.gap {
            out.extend_from_slice(&self.data[a.max(self.gap) + self.gap_len..b + self.gap_len]);
        }
        out
    }
    pub fn replace(&mut self, a: usize, b: usize, text: &[u16]) -> Splice {
        let (first, last) = (self.line_of(a), self.line_of(b));
        self.move_gap(a);
        self.gap_len += b - a;
        if self.gap_len < text.len() {
            // 多留一截空间，连续输入时不必次次搬移
            let grow = text.len() - self.gap_len + 256.max(self.len() / 64);
            let tail = self.gap + self.gap_len;
            let old = self.data.len();
            self.data.resize(old + grow, 0);
            self.data.copy_within(tail..old, tail + grow);
            self.gap_len += grow;
        }
        self.data[self.gap..self.gap + text.len()].copy_from_slice(text);
        self.gap += text.len();
        self.gap_len -= text.len();
        let fresh: Vec<usize> =
            text.iter().enumerate().filter(|(_, c)| **c == NL).map(|(i, _)| a + i + 1).collect();
        let added = fresh.len();
        self.starts.splice(first + 1..last + 1, fresh);
        let (grow, shrink) = (text.len(), b - a);
        if grow != shrink {
            for s in &mut self.starts[first + 1 + added..] {
                *s = *s + grow - shrink;
            }
        }
        Splice { line: first, removed: last - first, added }
    }
}
