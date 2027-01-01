# InspireAnything

**A light, native, fully offline writing app for the Mac.** Catch an idea from anywhere, or settle in for a long piece.

**English** · [简体中文](README.zh-CN.md)

[![86-second tour](film/poster.jpg)](docs/film.mp4)

*Click for an 86-second tour. It also plays the first time you open the app, and stays in the Help menu.*

![Main window](docs/main.png)

Built with Swift and Rust, with its own editor and live Markdown rendering. No third-party libraries, no web view, no network access, no accounts, no analytics. Notes are plain `.md` files in a folder you own, `~/InspireAnything` by default; change it in Settings.

## What it does

- **Live rendering**: Markdown is styled as you type, and symbols appear only where the caret is. Headings, lists, tasks, quotes, tables, code blocks and local images.
- **Multiple carets**: input methods such as Pinyin commit at every caret at once.
- **Syntax highlighting** in code blocks and in code files you open directly.
- **Quick notes**: press ⌥⌘N in any app, write, then ⌘↩ files the note in today's journal. Esc hides the panel and keeps your draft.
- **Files and search**: folder tree, quick open, full-text search, find and replace.
- **Four skins**, and an interface in English and Simplified Chinese.

![Quick note panel](docs/note.png)

## Keys

| Keys | Action |
|:--|:--|
| ⇧⌘L | Put a caret at the end of every selected line; press → to keep typing |
| ⌘D / ⌃⌘G | Select the next match / every match |
| ⌃⇧↑ / ⌃⇧↓ | Add a caret above / below |
| ⌥ drag, ⌘ click | Column selection, add a caret |
| ⌃⌘↑ / ⌃⌘↓ | Move lines up / down |
| ⇧⌘D, ⌃⇧K, ⌘J | Duplicate, delete, join lines |
| ⌘P, ⇧⌘F, ⌘F, ⌥⌘F | Quick open, search everything, find, replace |
| ⌘/, ⌘\ | Source mode (comment in code files), hide the sidebar |
| ⌘T, ⌘N | Today's journal, new note |

## Keeping your notes safe

- Saves about 0.8 seconds after you pause, and when you switch apps, close the window or quit.
- If a file was changed elsewhere it is never overwritten; you choose to keep both versions or one of them.
- Encoding (UTF-8, UTF-16, GB18030), line endings, permissions and tags are preserved.
- Remote images are not loaded, so nobody learns what you are reading.

## Measured

Apple M5, macOS 26.5, 2027-01-01:

| Item | Result |
|:--|:--|
| App / DMG | 4.4 MB / 3.2 MB, of which the tour video is 2.8 MB |
| Launch to first window | about 0.22 s |
| Memory, just launched, menu bar only | about 14 MB |
| Memory, main window open | 43–49 MB |
| Memory, after closing the main window | about 28 MB; 46–49 MB if you used settings, find and search |
| Memory, after closing the tour video | about 39 MB |
| Opening a 10 MB document | about 0.1 s to first screen |
| Typing in the middle of it, including layout and drawing | about 1.2 ms per character on average |

## Install

Requires macOS 14 or later on Apple silicon. The app is not notarized, so macOS blocks the first launch: click **Open Anyway** under System Settings → Privacy & Security.

## Build from source

You need the Xcode command line tools and Rust.

```bash
Scripts/build.sh          # app and DMG
Scripts/test.sh           # automated checks; renders go to build/shots
film/build.sh             # re-renders the tour video; needs Node, ffmpeg and the Lemo-Opuscar library
Scripts/probe.sh          # drives the real app and measures memory; takes over the foreground briefly
```

## Not there yet

Setext headings, indented code blocks, emphasis across lines, reference links, math, regex search, automatic renumbering of ordered lists, pasting or dropping images, and an Intel build.
