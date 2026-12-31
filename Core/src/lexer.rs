//! 代码高亮：一个逐行推进的通用词法器，行与行之间只传递一个很小的状态。

#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
pub struct Lex {
    pub mode: u8, // 0 普通 1 块注释 2 多行字符串 3 标签内
    pub arg: u8,  // 注释嵌套层数，或字符串的引号编号
}

pub const KEYWORD: u8 = 1;
pub const TYPE: u8 = 2;
pub const STRING: u8 = 3;
pub const NUMBER: u8 = 4;
pub const COMMENT: u8 = 5;
pub const FUNC: u8 = 6;
pub const CONST: u8 = 7;
pub const ATTR: u8 = 8;
pub const PROP: u8 = 9;

#[derive(PartialEq, Clone, Copy)]
enum Form { Code, Markup, Keyed, Css, Diff }

pub struct Lang {
    names: &'static str,
    form: Form,
    line: &'static [&'static str],
    block: Option<(&'static str, &'static str)>,
    nested: bool,
    /// 多行字符串的起止符
    multi: &'static [&'static str],
    quotes: &'static str,
    words: &'static str,
    types: &'static str,
    consts: &'static str,
    nocase: bool,
}

const BASE: Lang = Lang {
    names: "", form: Form::Code, line: &["//"], block: Some(("/*", "*/")), nested: false, multi: &[],
    quotes: "\"'", words: "", types: "", consts: "true false null nil None True False undefined NaN", nocase: false,
};

pub static LANGS: &[Lang] = &[
    Lang { names: "swift", nested: true, multi: &["\"\"\""], quotes: "\"",
        words: "actor any as associatedtype async await borrowing break case catch class consuming continue convenience default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let macro mutating nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet",
        ..BASE },
    Lang { names: "rust rs", nested: true, quotes: "\"",
        words: "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type union unsafe use where while",
        types: "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str", ..BASE },
    Lang { names: "javascript js jsx mjs cjs typescript ts tsx", multi: &["`"],
        words: "abstract as async await break case catch class const continue debugger declare default delete do else enum export extends finally for from function get if implements import in infer instanceof interface is keyof let namespace new of override private protected public readonly return satisfies set static super switch this throw try type typeof var void while with yield",
        types: "any bigint boolean never number object string symbol unknown", ..BASE },
    Lang { names: "python py", line: &["#"], block: None, multi: &["\"\"\"", "'''"],
        words: "and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield self cls",
        types: "int float str bool list dict set tuple bytes object", ..BASE },
    Lang { names: "go golang", multi: &["`"],
        words: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
        types: "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any", ..BASE },
    Lang { names: "c h cpp cc cxx hpp c++ m mm objc objective-c metal",
        words: "alignas alignof auto break case catch class const consteval constexpr continue co_await co_return co_yield decltype default delete do else enum explicit extern final for friend goto if inline mutable namespace new noexcept operator override private protected public register requires return sizeof static static_assert struct switch template this throw try typedef typename union using virtual volatile while",
        types: "bool char double float int long short signed unsigned void size_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t id BOOL", consts: "true false nullptr NULL nil YES NO", ..BASE },
    Lang { names: "java kotlin kt kts scala groovy", multi: &["\"\"\""],
        words: "abstract as assert break by case catch class companion const continue data def default do else enum extends final finally for fun goto if implements import in init inline instanceof interface internal is lateinit native new object open operator out override package private protected public record return sealed static super suspend switch synchronized this throw throws transient try val var volatile when where while yield",
        types: "boolean byte char double float int long short void", ..BASE },
    Lang { names: "csharp cs c#", words: "abstract as async await base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach get goto if implicit in init interface internal is lock namespace new operator out override params partial private protected public readonly record ref return sealed set sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using var virtual volatile when where while yield",
        types: "bool byte char decimal double float int long object sbyte short string uint ulong ushort void", ..BASE },
    Lang { names: "ruby rb", line: &["#"], block: None,
        words: "alias and begin break case class def defined? do else elsif end ensure extend for if in include module next not or private protected public raise redo require rescue retry return self super then undef unless until when while yield", ..BASE },
    Lang { names: "php", line: &["//", "#"], words: "abstract and array as break case catch class clone const continue declare default do echo else elseif extends final finally fn for foreach function global if implements include instanceof interface match namespace new or private protected public readonly require return static switch this throw trait try use var while yield", ..BASE },
    Lang { names: "lua", line: &["--"], block: Some(("--[[", "]]")), words: "and break do else elseif end for function goto if in local not or repeat return then until while", ..BASE },
    Lang { names: "shell sh bash zsh fish console", line: &["#"], block: None,
        words: "case do done elif else esac export fi for function if in local read return select set shift source then trap unset until while echo cd exit sudo", ..BASE },
    Lang { names: "sql", line: &["--"], nocase: true,
        words: "add all alter and as asc begin between by case check column commit constraint create cross database default delete desc distinct drop else end exists foreign from full group having if in index inner insert intersect into is join key left like limit not offset on or order outer over partition primary references replace returning right rollback select set table then transaction truncate union unique update using values view when where with",
        types: "bigint blob boolean char date datetime decimal double float int integer json numeric real text time timestamp uuid varchar", ..BASE },
    Lang { names: "json jsonc json5", ..BASE },
    Lang { names: "yaml yml toml ini conf env properties", form: Form::Keyed, line: &["#", ";"], block: None, consts: "true false null yes no on off", ..BASE },
    Lang { names: "css scss less", form: Form::Css, consts: "", ..BASE },
    Lang { names: "html xml svg plist vue", form: Form::Markup, line: &[], block: Some(("<!--", "-->")), ..BASE },
    Lang { names: "diff patch", form: Form::Diff, ..BASE },
    Lang { names: "makefile make dockerfile cmake", line: &["#"], block: None,
        words: "FROM RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG AS include ifeq ifneq ifdef else endif define endef", ..BASE },
];

/// 语言编号，0 表示不认识。
pub fn find(name: &str) -> u8 {
    let name = name.to_ascii_lowercase();
    if name.is_empty() {
        return 0;
    }
    LANGS.iter().position(|l| l.names.split(' ').any(|n| n == name)).map_or(0, |i| i as u8 + 1)
}
pub fn label(lang: u8) -> &'static str {
    if lang == 0 { "" } else { LANGS[lang as usize - 1].names.split(' ').next().unwrap_or("") }
}
pub fn comment(lang: u8) -> Option<&'static str> {
    if lang == 0 { None } else { LANGS[lang as usize - 1].line.first().copied() }
}

fn has(t: &[u16], i: usize, s: &str) -> bool {
    !s.is_empty() && t.len() >= i + s.len() && s.bytes().enumerate().all(|(k, b)| t[i + k] == b as u16)
}
fn ident(c: u16) -> bool {
    c == b'_' as u16 || c == b'$' as u16 || c > 127 && !(0x3000..0x3030).contains(&c) && !(0xff00..0xff20).contains(&c)
        || c < 128 && (c as u8).is_ascii_alphanumeric()
}
fn digit(c: u16) -> bool {
    (48..58).contains(&c)
}
fn listed(list: &str, w: &str, nocase: bool) -> bool {
    list.split(' ').any(|x| x == w || nocase && x.eq_ignore_ascii_case(w))
}

/// 给一行代码上色。out 收到 (起, 止, 类别)，返回行末状态。
pub fn line(lang: u8, t: &[u16], start: Lex, out: &mut Vec<(usize, usize, u8)>) -> Lex {
    if lang == 0 || lang as usize > LANGS.len() {
        return Lex::default();
    }
    let l = &LANGS[lang as usize - 1];
    let n = t.len();
    let mut st = start;
    let mut i = 0;
    if l.form == Form::Diff {
        let k = match t.first().map(|c| *c as u8) {
            Some(b'+') => STRING,
            Some(b'-') => KEYWORD,
            Some(b'@') => FUNC,
            _ => 0,
        };
        if k > 0 {
            out.push((0, n, k));
        }
        return st;
    }
    if l.form == Form::Keyed && st.mode == 0 {
        // 键名：冒号或等号之前的部分
        let mut a = 0;
        while a < n && (t[a] == 32 || t[a] == 9 || t[a] == b'-' as u16 && t.get(a + 1) == Some(&32)) {
            a += 1;
        }
        if t.get(a) == Some(&(b'[' as u16)) && t.last() == Some(&(b']' as u16)) {
            out.push((a, n, TYPE));
            return st;
        }
        let mut b = a;
        while b < n && (ident(t[b]) || t[b] == b'-' as u16 || t[b] == b'.' as u16) {
            b += 1;
        }
        let mut c = b;
        while c < n && t[c] == 32 {
            c += 1;
        }
        if b > a && c < n && (t[c] == b':' as u16 || t[c] == b'=' as u16) {
            out.push((a, b, PROP));
            i = c + 1;
        }
    }
    while i < n {
        match st.mode {
            1 => {
                let (open, close) = l.block.unwrap_or(("", ""));
                let a = i;
                while i < n {
                    if has(t, i, close) {
                        i += close.len();
                        st.arg = st.arg.saturating_sub(1);
                        if st.arg == 0 {
                            st.mode = 0;
                            break;
                        }
                    } else if l.nested && has(t, i, open) {
                        i += open.len();
                        st.arg = st.arg.saturating_add(1);
                    } else {
                        i += 1;
                    }
                }
                out.push((a, i, COMMENT));
                continue;
            }
            2 => {
                let q = l.multi.get(st.arg as usize).copied().unwrap_or("");
                let a = i;
                while i < n {
                    if t[i] == b'\\' as u16 {
                        i = (i + 2).min(n);
                    } else if has(t, i, q) {
                        i += q.len();
                        st = Lex::default();
                        break;
                    } else {
                        i += 1;
                    }
                }
                out.push((a, i, STRING));
                continue;
            }
            _ => {}
        }
        if let Some((open, _)) = l.block {
            if has(t, i, open) {
                out.push((i, i + open.len(), COMMENT));
                i += open.len();
                st = Lex { mode: 1, arg: 1 };
                continue;
            }
        }
        if st.mode == 0 && l.line.iter().any(|s| has(t, i, s)) {
            let shell = l.line[0] == "#";
            if !shell || i == 0 || t[i - 1] == 32 || t[i - 1] == 9 {
                out.push((i, n, COMMENT));
                return st;
            }
        }
        if let Some(k) = l.multi.iter().position(|q| has(t, i, q)) {
            let w = l.multi[k].len();
            out.push((i, i + w, STRING));
            i += w;
            st = Lex { mode: 2, arg: k as u8 };
            continue;
        }
        let c = t[i];
        if l.form == Form::Markup {
            if st.mode == 0 {
                if c == b'<' as u16 {
                    let a = i;
                    i += 1;
                    while i < n && (ident(t[i]) || matches!(t[i] as u8, b'/' | b'-' | b':' | b'!' | b'?') && t[i] < 128) {
                        i += 1;
                    }
                    out.push((a, i, KEYWORD));
                    st.mode = 3;
                } else {
                    i += 1;
                }
                continue;
            }
            if c == b'>' as u16 {
                out.push((i, i + 1, KEYWORD));
                st.mode = 0;
                i += 1;
                continue;
            }
        }
        if c < 128 && l.quotes.as_bytes().contains(&(c as u8)) {
            let a = i;
            i += 1;
            while i < n && t[i] != c {
                i += if t[i] == b'\\' as u16 { 2 } else { 1 };
            }
            i = (i + 1).min(n);
            let mut k = i;
            while k < n && t[k] == 32 {
                k += 1;
            }
            let key = l.names.starts_with("json") && t.get(k) == Some(&(b':' as u16));
            out.push((a, i, if key { PROP } else { STRING }));
            continue;
        }
        if digit(c) && (i == 0 || !ident(t[i - 1])) || l.form == Form::Css && c == b'#' as u16 && i > 0 && t[..i].contains(&(b':' as u16)) {
            let a = i;
            i += 1;
            while i < n && (ident(t[i]) && t[i] < 128 || t[i] == b'.' as u16 && t.get(i + 1).is_some_and(|c| digit(*c))) {
                i += 1;
            }
            out.push((a, i, NUMBER));
            continue;
        }
        if (c == b'@' as u16 || c == b'#' as u16) && t.get(i + 1).is_some_and(|c| ident(*c) || *c == b'[' as u16) {
            let a = i;
            i += 1;
            while i < n && (ident(t[i]) || t[i] == b'[' as u16 && i == a + 1) {
                i += 1;
            }
            out.push((a, i, ATTR));
            continue;
        }
        if ident(c) {
            let a = i;
            while i < n && (ident(t[i]) || l.form != Form::Code && t[i] == b'-' as u16) {
                i += 1;
            }
            let w = String::from_utf16_lossy(&t[a..i]);
            let mut k = i;
            while k < n && t[k] == 32 {
                k += 1;
            }
            let next = t.get(k).copied().unwrap_or(0);
            let kind = if l.form == Form::Markup {
                PROP
            } else if l.form == Form::Css {
                if next == b':' as u16 { PROP } else if next == b'(' as u16 { FUNC } else { 0 }
            } else if listed(l.words, &w, l.nocase) {
                KEYWORD
            } else if listed(l.types, &w, l.nocase) {
                TYPE
            } else if listed(l.consts, &w, l.form == Form::Keyed) {
                CONST
            } else if w.starts_with('$') {
                PROP
            } else if t.get(i) == Some(&(b'(' as u16)) || t.get(i) == Some(&(b'!' as u16)) && l.names.starts_with("rust") {
                FUNC
            } else if w.as_bytes()[0].is_ascii_uppercase() && l.form == Form::Code && !l.nocase {
                if w.len() > 1 && w.bytes().all(|b| b.is_ascii_uppercase() || b == b'_' || b.is_ascii_digit()) { CONST } else { TYPE }
            } else {
                0
            };
            if kind > 0 {
                out.push((a, i, kind));
            }
            continue;
        }
        i += 1;
    }
    st
}
