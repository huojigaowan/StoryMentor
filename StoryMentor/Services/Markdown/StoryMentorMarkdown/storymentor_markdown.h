#ifndef STORYMENTOR_MARKDOWN_H
#define STORYMENTOR_MARKDOWN_H

/* The 文库's Markdown engine: cmark-gfm (Apple's swift-cmark, gfm branch)
 * behind a flat interface. A parse returns its nodes in document order, each
 * with its parent and its source position (1-based lines and byte columns of
 * the UTF-8 that was parsed), so Swift reads one array instead of walking
 * cmark's tree. */

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    /* The block structure of whole lines, in the 文库's dialect: every line
     * a paragraph, no setext headings, no indented code, no HTML blocks, no
     * link reference definitions, GFM tables. Leaf blocks get no inline
     * children. */
    SMParseBlocks = 1,
    /* The inline marks of one line, read as written (whitespace kept, no
     * link reference definition taken out): CJK friendly emphasis,
     * ~~strikethrough~~, autolinks. */
    SMParseInlines = 2,
    /* Common Markdown as GitHub reads it (cmark-gfm defaults with tables,
     * strikethrough and autolinks), for checking the engine itself. */
    SMParseStandard = 3,
} SMParseMode;

typedef enum {
    SMNodeDocument = 0,
    SMNodeBlockQuote,
    SMNodeList,
    SMNodeItem,
    SMNodeCodeBlock,
    SMNodeHTMLBlock,
    SMNodeParagraph,
    SMNodeHeading,
    SMNodeThematicBreak,
    SMNodeTable,
    SMNodeTableRow,
    SMNodeTableCell,
    SMNodeText,
    SMNodeSoftBreak,
    SMNodeLineBreak,
    SMNodeCode,
    SMNodeHTMLInline,
    SMNodeEmph,
    SMNodeStrong,
    SMNodeLink,
    SMNodeImage,
    SMNodeStrikethrough,
    SMNodeOther,
} SMNodeKind;

typedef struct {
    int32_t kind;        /* SMNodeKind */
    int32_t parent;      /* index of the parent node, -1 for the document */
    int32_t startLine;   /* 1-based */
    int32_t startColumn; /* 1-based byte column */
    int32_t endLine;
    int32_t endColumn;   /* inclusive; 0 when the node ends before its line */
    /* Heading: level, setext (1/0). List: 1 bullet / 2 ordered, start
     * number, 1 period / 2 paren. Code block: fenced (1/0), fence byte,
     * fence length. Table row: 1 for the header row. Table: columns.
     * Link and image: the byte column of the ] closing the label, and the
     * title's offset in `strings` (-1 when none). */
    int32_t value1;
    int32_t value2;
    int32_t value3;
    /* Offset in `strings`, -1 when none: a link's or image's address, a
     * code block's info string, a table's alignments (one of l c r or a
     * space per column). */
    int32_t text;
} SMNode;

typedef struct {
    SMNode *nodes;
    int32_t count;
    /* The NUL-terminated strings the nodes point at. */
    char *strings;
    int32_t stringsLength;
} SMTree;

/* Parses `length` bytes of UTF-8. Returns NULL only when out of memory. */
SMTree *sm_parse(const char *text, size_t length, SMParseMode mode);
void sm_tree_free(SMTree *tree);

/* Adds `delta` to `count` values: the offsets of the lines after an edit.
 * A plain C loop, quick in a Debug build as well. */
void sm_shift(intptr_t *values, size_t count, intptr_t delta);

#ifdef __cplusplus
}
#endif

#endif
