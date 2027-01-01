use inspire_core::editor::{Editor, Kind, Sel};
use inspire_core::markdown::{self as md, Class};
use inspire_core::{lexer, search};

fn u(s: &str) -> Vec<u16> { s.encode_utf16().collect() }
fn open(s: &str) -> Editor { Editor::new(u(s), true, 0) }
fn text(e: &mut Editor) -> String { String::from_utf16_lossy(e.buf.all()) }
fn at(e: &mut Editor, v: &[(usize, usize)]) { e.set_sels(v.iter().map(|(a, b)| Sel::new(*a, *b)).collect(), v.len() - 1) }
fn heads(e: &Editor) -> Vec<usize> { e.sels.iter().map(|s| s.head).collect() }
/// 某一行里带有指定样式的文字
fn styled(s: &str, style: u32) -> String {
    let mut e = open(&format!("{s}\n\n"));
    let n = e.buf.len();
    at(&mut e, &[(n, n)]);
    e.read(0);
    let t = e.text.clone();
    e.runs.iter().filter(|r| r.style & style != 0 && r.style & md::SYNTAX == 0).map(|r| String::from_utf16_lossy(&t[r.start as usize..r.end as usize])).collect::<Vec<_>>().join("|")
}
fn shown(s: &str) -> String {
    let mut e = open(&format!("{s}\n\n"));
    let n = e.buf.len();
    at(&mut e, &[(n, n)]);
    e.read(0);
    let t = e.text.clone();
    e.runs.iter().filter(|r| r.style & md::HIDE == 0).map(|r| String::from_utf16_lossy(&t[r.start as usize..r.end as usize])).collect()
}

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> usize { self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17; (self.0 >> 11) as usize }
    fn below(&mut self, n: usize) -> usize { if n == 0 { 0 } else { self.next() % n } }
}

#[test]
fn inline_styles() {
    assert_eq!(styled("这是**重点**和*斜体*", md::BOLD), "重点");
    assert_eq!(styled("这是**重点**和*斜体*", md::ITALIC), "斜体");
    assert_eq!(styled("**重点。**后文紧跟", md::BOLD), "重点。");
    assert_eq!(styled("他说**“你好”**然后走了", md::BOLD), "“你好”");
    assert_eq!(styled("***both***", md::BOLD), "both");
    assert_eq!(styled("***both***", md::ITALIC), "both");
    assert_eq!(styled("snake_case_name", md::ITALIC), "");
    assert_eq!(styled("`a*b*` ~~x~~ ==y==", md::CODE), "a*b*");
    assert_eq!(styled("`a*b*` ~~x~~ ==y==", md::STRIKE), "x");
    assert_eq!(styled("`a*b*` ~~x~~ ==y==", md::MARK), "y");
    assert_eq!(styled("2 * 3 * 4", md::ITALIC), "");
    assert_eq!(shown("看[文档](https://a.b/c_(d))吧"), "看文档吧");
    assert_eq!(shown(r"\*不是斜体\*"), "*不是斜体*");
    assert_eq!(styled("见 https://a.b/c。后文", md::LINK), "https://a.b/c");
    assert_eq!(shown("a ** b"), "a ** b");
}

#[test]
fn reveal_near_caret() {
    let mut e = open("前 **粗** 后 `码` 尾\n");
    at(&mut e, &[(0, 0)]);
    let far = e.read(0);
    assert_eq!(e.runs.iter().filter(|r| r.style & md::HIDE != 0).count(), 4);
    at(&mut e, &[(4, 4)]);
    let near = e.read(0);
    assert_eq!(e.runs.iter().filter(|r| r.style & md::HIDE != 0).count(), 2);
    assert_ne!(far, near);
    let end = e.buf.len();
    at(&mut e, &[(end, end)]);
    assert_eq!(e.line_key(0), 0);
}

#[test]
fn blocks() {
    let e = open("# 标题\n\n- 一\n  - 二\n1. 三\n- [x] 四\n> 引用\n> - 五\n\n```swift\nlet a = 1\n```\n---\n| a | b |\n|---|:-:|\n| 1 | 2 |\n完\n![图](a.png)");
    use Class::*;
    let c: Vec<Class> = e.blocks.iter().map(|b| b.class).collect();
    assert_eq!(c, [Heading, Blank, List, List, List, List, Para, List, Blank, FenceOpen, Code, FenceClose, Rule, TableHead, TableDelim, TableRow, Para, Image]);
    assert_eq!((e.blocks[3].level, e.blocks[4].ordered, e.blocks[5].task, e.blocks[7].quote), (1, true, 2, 1));
    assert_eq!(e.table_range(15), Some((13, 15)));
    assert_eq!(md::cells(&u(r"| a \| b | `x|y` |  |")).len(), 3);
    assert_eq!(open("---\ntitle: x\n---\n正文").blocks[1].class, Front);
}

#[test]
fn split_into_lines_puts_a_caret_at_every_line_end() {
    let mut e = open("alpha\n第二行\n\ngamma");
    let n = e.buf.len();
    at(&mut e, &[(0, n)]);
    e.split_lines();
    assert_eq!(heads(&e), [5, 9, 10, 16]);
    e.go(true, false, false);
    e.insert(&u("；"), true);
    assert_eq!(text(&mut e), "alpha；\n第二行；\n；\ngamma；");
    e.undo();
    assert_eq!(text(&mut e), "alpha\n第二行\n\ngamma");
}

#[test]
fn composing_goes_to_every_caret_and_undoes_once() {
    let mut e = open("a\nb\nc");
    at(&mut e, &[(1, 1), (3, 3), (5, 5)]);
    for s in ["n", "ni", "ni h", "ni hao"] {
        e.compose(&u(s), (s.len(), 0));
    }
    assert_eq!(text(&mut e), "ani hao\nbni hao\ncni hao");
    assert_eq!(e.marked().len(), 3);
    // 系统上屏时会先丢掉组合内容再插入
    e.cancel();
    e.insert(&u("你好"), true);
    assert_eq!(text(&mut e), "a你好\nb你好\nc你好");
    assert_eq!(heads(&e), [3, 7, 11]);
    e.undo();
    assert_eq!(text(&mut e), "a\nb\nc");
    assert!(!e.undo());
    e.redo();
    assert_eq!(text(&mut e), "a你好\nb你好\nc你好");
}
#[test]
fn composing_over_a_selection_can_be_cancelled() {
    let mut e = open("hello world");
    at(&mut e, &[(0, 5)]);
    e.compose(&u("ni"), (2, 0));
    assert_eq!(text(&mut e), "ni world");
    e.cancel();
    assert_eq!(text(&mut e), "hello world");
    assert_eq!((e.sels[0].lo(), e.sels[0].hi()), (0, 5));
}

#[test]
fn occurrences() {
    let mut e = open("foo bar foo baz foo");
    at(&mut e, &[(1, 1)]);
    e.next_same(false);
    assert_eq!((e.sels[0].lo(), e.sels[0].hi()), (0, 3));
    e.next_same(false);
    e.next_same(false);
    assert_eq!(heads(&e), [3, 11, 19]);
    e.insert(&u("x"), true);
    assert_eq!(text(&mut e), "x bar x baz x");
    let mut e = open("foo bar foo baz foo");
    at(&mut e, &[(0, 3)]);
    e.next_same(true);
    assert_eq!(heads(&e), [11]);
    e.all_same();
    assert_eq!(e.sels.len(), 3);
}

#[test]
fn line_commands() {
    let mut e = open("a\nb\nc");
    at(&mut e, &[(2, 2)]);
    e.move_lines(false);
    assert_eq!(text(&mut e), "b\na\nc");
    assert_eq!(heads(&e), [0]);
    e.move_lines(true);
    e.move_lines(true);
    assert_eq!(text(&mut e), "a\nc\nb");
    e.duplicate();
    assert_eq!(text(&mut e), "a\nc\nb\nb");
    e.delete_lines();
    assert_eq!(text(&mut e), "a\nc\nb");
    at(&mut e, &[(0, 5)]);
    e.join();
    assert_eq!(text(&mut e), "a c b");
    let mut e = open("你好\n世界");
    e.join();
    assert_eq!(text(&mut e), "你好世界");
}

#[test]
fn smart_newline() {
    let run = |s: &str| {
        let mut e = open(s);
        let n = e.buf.len();
        at(&mut e, &[(n, n)]);
        e.newline(false);
        (text(&mut e), heads(&e)[0])
    };
    assert_eq!(run("- 一").0, "- 一\n- ");
    assert_eq!(run("9. 一").0, "9. 一\n10. ");
    assert_eq!(run("- [x] 一").0, "- [x] 一\n- [ ] ");
    assert_eq!(run("- 一\n- ").0, "- 一\n");
    assert_eq!(run("> 引").0, "> 引\n> ");
    assert_eq!(run("> 引\n> ").0, "> 引\n");
    assert_eq!(run("```js"), ("```js\n\n```".into(), 6));
    assert_eq!(run("```js\nif {").0, "```js\nif {\n    ");
}

#[test]
fn formatting_toggles() {
    let mut e = open("一段文字");
    at(&mut e, &[(0, 2)]);
    e.wrap("**");
    assert_eq!(text(&mut e), "**一段**文字");
    e.wrap("*");
    assert_eq!(text(&mut e), "***一段***文字");
    e.wrap("**");
    e.prefix(2);
    assert!(text(&mut e).starts_with("## "));
    e.prefix(2);
    assert!(!text(&mut e).starts_with('#'));
    let mut e = open("- [ ] 买菜");
    e.toggle_task(0);
    assert_eq!(text(&mut e), "- [x] 买菜");
    let mut e = open("## 标题");
    at(&mut e, &[(3, 3)]);
    e.backspace(false);
    assert_eq!(text(&mut e), "标题");
}

#[test]
fn table_tab() {
    let mut e = open("| a | b |\n|---|---|\n| 1 | 2 |");
    at(&mut e, &[(2, 2)]);
    e.tab(false);
    assert_eq!((e.sels[0].lo(), e.sels[0].hi()), (6, 7));
    e.tab(false);
    e.tab(false);
    e.tab(false);
    assert_eq!(text(&mut e), "| a | b |\n|---|---|\n| 1 | 2 |\n|  |  |");
    for cell in ["3", "4"] {
        e.insert(&u(cell), false);
        e.tab(false);
    }
    assert!(text(&mut e).contains("\n| 3 | 4 |\n"), "空格子填完两边都有空格");
}

#[test]
fn find_and_replace() {
    let mut e = open("Foo foo FOO food 你好");
    assert_eq!(e.search(&u("foo"), false, false).len(), 4);
    assert_eq!(e.search(&u("foo"), true, false).len(), 2);
    assert_eq!(e.search(&u("foo"), false, true).len(), 3);
    e.matches = e.search(&u("foo"), false, true);
    assert_eq!(e.replace_all(&u("条")), 3);
    assert_eq!(text(&mut e), "条 条 条 food 你好");
    e.undo();
    assert_eq!(text(&mut e), "Foo foo FOO food 你好");
    assert_eq!(open("你好 world 再见 it's").count().0, 7);
}

#[test]
fn highlight_carries_state() {
    let sw = lexer::find("swift");
    let mut out = vec![];
    let st = lexer::line(sw, &u("let a = \"x\" /* 开"), Default::default(), &mut out);
    assert_eq!(st.mode, 1);
    assert_eq!(out.iter().map(|t| t.2).collect::<Vec<_>>(), [lexer::KEYWORD, lexer::STRING, lexer::COMMENT, lexer::COMMENT]);
    assert_eq!(lexer::line(sw, &u("完 */ var"), st, &mut out).mode, 0);
    for l in 1..=lexer::LANGS.len() as u8 {
        for s in ["", "\\", "\"", "'\\", "<a b='", "/*", "```", "#", "@[", "a:", "🙂\"\"\"", "--[["] {
            let mut st = Default::default();
            for _ in 0..3 {
                let mut o = vec![];
                st = lexer::line(l, &u(s), st, &mut o);
                assert!(o.iter().all(|t| t.0 <= t.1 && t.1 <= u(s).len()), "{l} {s:?} {o:?}");
            }
        }
    }
}

/// 随机编辑：文本与朴素实现一致，增量解析与重新打开一致，撤销能原路退回。
#[test]
fn random_edits_match_a_plain_model() {
    let bits = ["a", "字", "\n", "\n\n", "- ", "# ", "```\n", "```swift\n", "> ", "|a|b|\n|-|-|\n|1|2|\n", "**", "`", "  ", "[x](y)", "🙂", "/* ", "*/", "1. ", "---\n", "| "];
    for seed in 1..=120u64 {
        let mut r = Rng(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15));
        let mut e = open("# 起\n\n- 一\n- 二\n\n```rust\nfn a() {}\n```\n");
        let mut model = text(&mut e).encode_utf16().collect::<Vec<u16>>();
        let mut past = vec![model.clone()];
        let mut seen = std::collections::HashMap::new();
        for step in 0..60 {
            let n = model.len();
            let k = 1 + r.below(4);
            let v: Vec<(usize, usize)> = (0..k).map(|_| { let a = r.below(n + 1); (a, if r.below(2) == 0 { a } else { (a + r.below(12)).min(n) }) }).collect();
            at(&mut e, &v);
            let ins = u(bits[r.below(bits.len())]);
            let sels = e.sels.clone();
            for s in sels.iter().rev() {
                model.splice(s.lo()..s.hi(), ins.iter().copied());
            }
            e.insert(&ins, false);
            assert_eq!(e.buf.all(), &model[..], "seed {seed} step {step}");
            if past.last() != Some(&model) || !ins.is_empty() {
                past.push(model.clone());
            }
            if r.below(4) == 0 {
                match r.below(9) {
                    0 => e.move_lines(true), 1 => e.duplicate(), 2 => e.delete_lines(), 3 => e.join(), 4 => e.indent(false),
                    5 => e.newline(false), 6 => e.backspace(false), 7 => e.prefix(9), _ => e.wrap("**"),
                }
                model = e.buf.all().to_vec();
                past.push(model.clone());
            }
            let mut fresh = Editor::new(model.clone(), true, 0);
            assert_eq!(e.buf.lines(), fresh.buf.lines());
            assert_eq!(e.blocks, fresh.blocks, "seed {seed} step {step}\n{}", String::from_utf16_lossy(&model));
            for l in 0..e.buf.lines() {
                assert_eq!((e.buf.line_start(l), e.buf.line_end(l)), (fresh.buf.line_start(l), fresh.buf.line_end(l)));
                if e.buf.line_end(l) > e.buf.line_start(l) {
                    let body = e.buf.copy(e.buf.line_start(l), e.buf.line_end(l));
                    // 内容变了，标记必须跟着变，否则界面会显示旧的一行
                    if let Some(old) = seen.insert(e.stamps[l], body.clone()) {
                        assert_eq!(old, body, "seed {seed} step {step} 行 {l} 标记没更新");
                    }
                }
                e.read(l);
                fresh.read(l);
                assert_eq!(e.runs.last().map(|x| x.end), fresh.runs.last().map(|x| x.end));
                assert!(e.heights.get(l) > 0.0);
            }
        }
        past.dedup();
        assert_eq!(past.pop().unwrap(), e.buf.all());
        while e.undo() {
            let now = e.buf.all().to_vec();
            if past.last() == Some(&now) {
                past.pop();
            }
        }
        assert!(past.is_empty(), "seed {seed}: 剩 {}", past.len());
        while e.redo() {}
        assert_eq!(e.buf.all(), &model[..]);
    }
}

#[test]
fn heights_follow_edits() {
    let mut r = Rng(7);
    let mut h = inspire_core::heights::Heights::default();
    let mut m: Vec<f32> = (0..2000).map(|i| (i % 7) as f32 + 1.0).collect();
    h.reset(m.clone());
    for _ in 0..3000 {
        let i = r.below(m.len());
        match r.below(3) {
            0 => { let v = r.below(90) as f32 + 1.0; m[i] = v; h.set(i, v); }
            1 => { m.splice(i..i, [0.0, 0.0]); h.splice(i, 0, 2); h.set(i, 5.0); h.set(i + 1, 6.0); m[i] = 5.0; m[i + 1] = 6.0; }
            _ => { let k = 2.min(m.len() - i); m.drain(i..i + k); h.splice(i, k, 0); }
        }
        let j = r.below(m.len());
        let want: f64 = m[..j].iter().map(|v| *v as f64).sum();
        assert_eq!(h.y(j), want);
        assert_eq!(h.line_at(want + 0.5), j);
    }
}

#[test]
fn folder_search() {
    let dir = std::env::temp_dir().join(format!("inspire-test-{}", std::process::id()));
    std::fs::create_dir_all(dir.join("子目录/node_modules")).unwrap();
    std::fs::write(dir.join("a.md"), "第一行\r\n  这里有灵感 Idea 在此\r\n").unwrap();
    std::fs::write(dir.join("子目录/b.txt"), "no\nanother IDEA").unwrap();
    std::fs::write(dir.join("子目录/node_modules/c.md"), "idea").unwrap();
    std::fs::write(dir.join("图.png"), "idea").unwrap();
    let stop = std::sync::atomic::AtomicI32::new(0);
    let hits = search::search(&dir, "idea", 100, &stop);
    assert_eq!(hits.len(), 2);
    let h = hits.iter().find(|h| h.path == "a.md").unwrap();
    assert_eq!((h.line, h.col, h.len), (1, 8, 4));
    let p: Vec<u16> = h.preview.encode_utf16().collect();
    assert_eq!(String::from_utf16_lossy(&p[h.at..h.at + h.len]), "Idea");
    assert_eq!(search::search(&dir, "灵感", 100, &stop).len(), 1);
    assert_eq!(search::walk(&dir).len(), 3);
    std::fs::remove_dir_all(&dir).unwrap();
    assert!(search::fuzzy("rwd", "日记/readme-wd.md") > 0);
    assert!(search::fuzzy("日记", "手帐/日记.md") > search::fuzzy("日记", "日x/记录.md"));
    assert_eq!(search::fuzzy("zzz", "a.md"), 0);
}

/// 大文件耗时，用 cargo test --release -- --ignored --nocapture 查看。
#[test]
#[ignore]
fn timing() {
    let unit = "## 小节\n\n这里是一段**中文**正文，夹着 `code` 和 [链接](https://a.b)，长度接近真实文章的一行，继续写下去直到够长为止。\n\n- 列表一\n- 列表二\n\n```swift\nlet a = 1 // 注释\n```\n\n";
    let s = unit.repeat(10 * 1024 * 1024 / unit.len());
    let ms = |t: std::time::Instant| t.elapsed().as_secs_f64() * 1000.0;
    let t = std::time::Instant::now();
    let mut e = open(&s);
    println!("打开 {:.1} MB / {} 行: {:.1} ms", s.len() as f64 / 1048576.0, e.buf.lines(), ms(t));
    let mid = e.buf.len() / 2;
    at(&mut e, &[(mid, mid)]);
    let mut worst = 0f64;
    let all = std::time::Instant::now();
    for _ in 0..200 {
        let t = std::time::Instant::now();
        e.insert(&u("字"), true);
        e.heights.total();
        worst = worst.max(ms(t));
    }
    println!("中部输入 200 字: 平均 {:.3} ms, 最慢 {:.3} ms", ms(all) / 200.0, worst);
    let t = std::time::Instant::now();
    e.newline(false);
    e.heights.total();
    println!("中部换行: {:.3} ms", ms(t));
    let t = std::time::Instant::now();
    e.insert(&u("```\n"), false);
    println!("插入未闭合代码块: {:.1} ms", ms(t));
    e.undo();
    let step = e.buf.lines() / 1000;
    let v = (0..1000).map(|i| Sel::at(e.buf.line_end(i * step))).collect();
    e.set_sels(v, 0);
    let t = std::time::Instant::now();
    e.commit(vec![], e.sels.clone(), 0, Kind::Other);
    e.insert(&u("x"), true);
    println!("1000 个光标输入一字: {:.1} ms", ms(t));
    let t = std::time::Instant::now();
    let k = e.search(&u("链接"), false, false).len();
    println!("文内查找 {k} 处: {:.1} ms", ms(t));
}
