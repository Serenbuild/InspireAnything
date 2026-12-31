#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
// 偏移一律是 UTF-16。指针只在本次调用期间有效；insp_read 的指针到下一次调用前有效。

typedef struct Editor Editor;
typedef struct { size_t a, b; } InspRange;
typedef struct { size_t anchor, head; float goal; } InspCursor;
typedef struct { uint32_t start, end, style; } InspRun;
typedef struct { uint32_t a, b, url_a, url_b; } InspLink;
typedef struct {
  const uint16_t *text; size_t len;
  const InspRun *runs; size_t run_count;
  const InspLink *links; size_t link_count;
  uint64_t key; uint32_t stamp;
  uint8_t cls, quote, level, ordered, task, lang;
  uint16_t quote_end, marker, content;
} InspLine;
typedef struct {
  const uint8_t *path; size_t path_len;
  const uint8_t *preview; size_t preview_len;
  size_t line, col, len, at;
} InspHit;

enum { SBold = 1, SItalic = 2, SStrike = 4, SCode = 8, SLink = 16, SMark = 32, SSyntax = 64, SHide = 128, SUrl = 256, SImage = 512 };
enum { CPara, CBlank, CHeading, CFenceOpen, CFenceClose, CCode, CList, CRule, CTableHead, CTableDelim, CTableRow, CFront, CImage };
// insp_cmd 的编号
enum {
  KNewline = 1, KBackspace, KDelete, KTab, KIndent,
  KMove = 10, // arg：1 向后 2 按词 4 扩展选区
  KUndo = 20, KRedo,
  KSplitLines = 30, KNextSame, KAllSame, KSelectLine, KSingle,
  KMoveLines = 40, KDuplicate, KDeleteLines, KJoin, KOpenLine, KComment,
  KWrap = 50, KPrefix, KFence, KTask,
  KCanUndo = 60, KCanRedo
};

void insp_probe(size_t (*)(int32_t kind, const uint16_t *, size_t len, size_t at));
uint8_t insp_lang(const uint8_t *, size_t);
size_t insp_lang_label(uint8_t, uint8_t *, size_t);
Editor *insp_open(const uint8_t *, size_t, int32_t kind, uint8_t lang, uint8_t *crlf);
void insp_free(Editor *);
void insp_export(Editor *, uint8_t crlf, void *, void (*)(void *, const uint8_t *, size_t));
size_t insp_len(Editor *);
size_t insp_lines(Editor *);
uint64_t insp_rev(Editor *);
size_t insp_line_of(Editor *, size_t);
InspRange insp_line_range(Editor *, size_t);
size_t insp_text(Editor *, size_t, size_t, uint16_t *);
uint32_t insp_stamp(Editor *, size_t);
uint8_t insp_class(Editor *, size_t);
uint64_t insp_key(Editor *, size_t);
InspLine insp_read(Editor *, size_t);
bool insp_table(Editor *, size_t, InspRange *);
size_t insp_cells(Editor *, size_t, bool align, InspRange *, size_t);

void insp_metrics(Editor *, float line, const float *heading6, float row);
float insp_height(Editor *, size_t);
bool insp_set_height(Editor *, size_t, float);
double insp_y(Editor *, size_t);
double insp_total(Editor *);
size_t insp_line_at(Editor *, double);

size_t insp_sel_count(Editor *);
size_t insp_sel_main(Editor *);
void insp_sels(Editor *, InspCursor *);
void insp_set_sels(Editor *, const InspCursor *, size_t, size_t main);
void insp_hold(Editor *, bool);
void insp_source(Editor *, bool);

void insp_insert(Editor *, const uint16_t *, size_t, bool typed);
void insp_paste(Editor *, const uint16_t *, size_t);
void insp_replace(Editor *, size_t, size_t, const uint16_t *, size_t);
void insp_compose(Editor *, const uint16_t *, size_t, size_t at, size_t len);
bool insp_composing(Editor *);
void insp_finish(Editor *);
bool insp_marked(Editor *, InspRange *);
size_t insp_marked_all(Editor *, InspRange *, size_t);
void insp_erase_to(Editor *, const size_t *, size_t);
bool insp_copy(Editor *, void *, void (*)(void *, const uint16_t *, size_t));
void insp_link(Editor *, const uint16_t *, size_t);
InspRange insp_word(Editor *, size_t);
bool insp_cmd(Editor *, int32_t, int32_t);

size_t insp_find(Editor *, const uint16_t *, size_t, bool cased, bool word);
size_t insp_matches(Editor *, size_t, size_t, InspRange *, size_t);
ptrdiff_t insp_match_from(Editor *, size_t, bool back, InspRange *);
size_t insp_replace_all(Editor *, const uint16_t *, size_t);
size_t insp_count(Editor *, size_t *chars);

void insp_walk(const uint8_t *, size_t, void *, void (*)(void *, const uint8_t *, size_t, bool dir, double modified));
void insp_search(const uint8_t *, size_t, const uint8_t *, size_t, size_t limit, const int32_t *cancel, void *, void (*)(void *, const InspHit *));
void insp_cancel(int32_t *);
int32_t insp_fuzzy(const uint8_t *, size_t, const uint8_t *, size_t);
