//! 行高索引：没排过版的行用估算值，滚动定位只需查前缀和。

const CHUNK: usize = 256;

#[derive(Default)]
pub struct Heights {
    vals: Vec<f32>,
    sums: Vec<f64>, // sums[k] 是第 k 块之前的总高
    good: usize,    // sums 前 good 项有效
}

impl Heights {
    pub fn reset(&mut self, vals: Vec<f32>) {
        self.vals = vals;
        self.good = 0;
    }
    pub fn splice(&mut self, line: usize, removed: usize, added: usize) {
        self.vals.splice(line..line + removed, std::iter::repeat_n(0.0, added));
        self.good = self.good.min(line / CHUNK + 1);
    }
    pub fn get(&self, line: usize) -> f32 {
        self.vals.get(line).copied().unwrap_or(0.0)
    }
    pub fn set(&mut self, line: usize, h: f32) -> bool {
        if line >= self.vals.len() || self.vals[line] == h {
            return false;
        }
        self.vals[line] = h;
        self.good = self.good.min(line / CHUNK + 1);
        true
    }
    fn ensure(&mut self) {
        let n = self.vals.len() / CHUNK + 2;
        if self.good >= n && self.sums.len() == n {
            return;
        }
        self.sums.resize(n, 0.0);
        self.sums[0] = 0.0;
        for k in self.good.max(1)..n {
            let a = (k - 1) * CHUNK;
            let b = (a + CHUNK).min(self.vals.len());
            self.sums[k] = self.sums[k - 1] + self.vals[a.min(b)..b].iter().map(|v| *v as f64).sum::<f64>();
        }
        self.good = n;
    }
    pub fn y(&mut self, line: usize) -> f64 {
        self.ensure();
        let line = line.min(self.vals.len());
        let k = line / CHUNK;
        self.sums[k] + self.vals[k * CHUNK..line].iter().map(|v| *v as f64).sum::<f64>()
    }
    pub fn total(&mut self) -> f64 {
        self.y(self.vals.len())
    }
    pub fn line_at(&mut self, y: f64) -> usize {
        self.ensure();
        let k = self.sums.partition_point(|s| *s <= y).saturating_sub(1).min(self.vals.len() / CHUNK);
        let mut top = self.sums[k];
        for i in k * CHUNK..self.vals.len() {
            top += self.vals[i] as f64;
            if top > y {
                return i;
            }
        }
        self.vals.len().saturating_sub(1)
    }
}
