#include "storymentor_markdown.h"

#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* cmark's own headers keep cmark's own style. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "../CMark/cmark-gfm.h"
#include "../CMark/cmark-gfm-core-extensions.h"
#include "../CMark/cmark-gfm-extension_api.h"
#include "../CMark/node.h"
#include "../CMark/strikethrough.h"
#include "../CMark/table.h"
#pragma clang diagnostic pop

static pthread_once_t sm_registered = PTHREAD_ONCE_INIT;

static void sm_register(void) { cmark_gfm_core_extensions_ensure_registered(); }

static void sm_attach(cmark_parser *parser, const char *name) {
    cmark_syntax_extension *extension = cmark_find_syntax_extension(name);
    if (extension) cmark_parser_attach_syntax_extension(parser, extension);
}

static int sm_options(SMParseMode mode) {
    switch (mode) {
    case SMParseBlocks:
        return CMARK_OPT_LINE_PARAGRAPHS | CMARK_OPT_NO_INDENTED_CODE | CMARK_OPT_NO_HTML_BLOCKS |
               CMARK_OPT_SKIP_INLINES;
    case SMParseInlines:
        /* LINE_PARAGRAPHS: a line is never a link reference definition. */
        return CMARK_OPT_PRESERVE_WHITESPACE | CMARK_OPT_LINE_PARAGRAPHS | CMARK_OPT_CJK_FRIENDLY |
               CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE;
    case SMParseStandard:
    default:
        return CMARK_OPT_DEFAULT;
    }
}

static cmark_parser *sm_parser(SMParseMode mode) {
    pthread_once(&sm_registered, sm_register);
    cmark_parser *parser = cmark_parser_new(sm_options(mode));
    if (!parser) return NULL;
    switch (mode) {
    case SMParseBlocks:
        sm_attach(parser, "table");
        break;
    case SMParseInlines:
        sm_attach(parser, "strikethrough");
        sm_attach(parser, "autolink");
        break;
    case SMParseStandard:
    default:
        sm_attach(parser, "table");
        sm_attach(parser, "strikethrough");
        sm_attach(parser, "autolink");
        sm_attach(parser, "tagfilter");
        sm_attach(parser, "tasklist");
        break;
    }
    return parser;
}

static int32_t sm_kind(cmark_node *node) {
    cmark_node_type type = cmark_node_get_type(node);
    if (type == CMARK_NODE_TABLE) return SMNodeTable;
    if (type == CMARK_NODE_TABLE_ROW) return SMNodeTableRow;
    if (type == CMARK_NODE_TABLE_CELL) return SMNodeTableCell;
    if (type == CMARK_NODE_STRIKETHROUGH) return SMNodeStrikethrough;
    switch (type) {
    case CMARK_NODE_DOCUMENT: return SMNodeDocument;
    case CMARK_NODE_BLOCK_QUOTE: return SMNodeBlockQuote;
    case CMARK_NODE_LIST: return SMNodeList;
    case CMARK_NODE_ITEM: return SMNodeItem;
    case CMARK_NODE_CODE_BLOCK: return SMNodeCodeBlock;
    case CMARK_NODE_HTML_BLOCK: return SMNodeHTMLBlock;
    case CMARK_NODE_PARAGRAPH: return SMNodeParagraph;
    case CMARK_NODE_HEADING: return SMNodeHeading;
    case CMARK_NODE_THEMATIC_BREAK: return SMNodeThematicBreak;
    case CMARK_NODE_TEXT: return SMNodeText;
    case CMARK_NODE_SOFTBREAK: return SMNodeSoftBreak;
    case CMARK_NODE_LINEBREAK: return SMNodeLineBreak;
    case CMARK_NODE_CODE: return SMNodeCode;
    case CMARK_NODE_HTML_INLINE: return SMNodeHTMLInline;
    case CMARK_NODE_EMPH: return SMNodeEmph;
    case CMARK_NODE_STRONG: return SMNodeStrong;
    case CMARK_NODE_LINK: return SMNodeLink;
    case CMARK_NODE_IMAGE: return SMNodeImage;
    default: return SMNodeOther;
    }
}

/* The strings a parse hands over, packed one after another. */
typedef struct {
    char *bytes;
    int32_t length;
    int32_t capacity;
    int failed;
} SMStrings;

/* The offset `string` (NUL-terminated, `length` bytes) is stored at; -1 when
 * there is none to store or no memory. */
static int32_t sm_store(SMStrings *strings, const char *string, size_t length) {
    if (!string || strings->failed) return -1;
    if (length > INT32_MAX / 2 || strings->length > INT32_MAX / 2 - (int32_t)length - 1) {
        strings->failed = 1;
        return -1;
    }
    int32_t needed = strings->length + (int32_t)length + 1;
    if (needed > strings->capacity) {
        int32_t grown = strings->capacity ? strings->capacity : 256;
        while (grown < needed) grown *= 2;
        char *bytes = realloc(strings->bytes, (size_t)grown);
        if (!bytes) {
            strings->failed = 1;
            return -1;
        }
        strings->bytes = bytes;
        strings->capacity = grown;
    }
    int32_t offset = strings->length;
    memcpy(strings->bytes + offset, string, length);
    strings->bytes[offset + (int32_t)length] = 0;
    strings->length = needed;
    return offset;
}

static int32_t sm_store_string(SMStrings *strings, const char *string) {
    return string ? sm_store(strings, string, strlen(string)) : -1;
}

static void sm_values(cmark_node *node, int32_t kind, SMNode *out, SMStrings *strings) {
    out->text = -1;
    switch (kind) {
    case SMNodeHeading:
        out->value1 = cmark_node_get_heading_level(node);
        out->value2 = node->as.heading.setext ? 1 : 0;
        break;
    case SMNodeList:
        out->value1 = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST ? 2 : 1;
        out->value2 = cmark_node_get_list_start(node);
        out->value3 = cmark_node_get_list_delim(node) == CMARK_PAREN_DELIM ? 2 : 1;
        break;
    case SMNodeCodeBlock: {
        out->value1 = node->as.code.fenced ? 1 : 0;
        out->value2 = node->as.code.fence_char;
        out->value3 = node->as.code.fence_length;
        const char *info = cmark_node_get_fence_info(node);
        if (info && *info) out->text = sm_store_string(strings, info);
        break;
    }
    case SMNodeTable: {
        int columns = cmark_gfm_extensions_get_table_columns(node);
        out->value1 = columns;
        uint8_t *alignments = cmark_gfm_extensions_get_table_alignments(node);
        if (columns > 0 && alignments) {
            char *letters = malloc((size_t)columns);
            if (letters) {
                for (int i = 0; i < columns; i++) {
                    uint8_t a = alignments[i];
                    letters[i] = (a == 'l' || a == 'c' || a == 'r') ? (char)a : ' ';
                }
                out->text = sm_store(strings, letters, (size_t)columns);
                free(letters);
            } else {
                strings->failed = 1;
            }
        }
        break;
    }
    case SMNodeTableRow:
        out->value1 = cmark_gfm_extensions_get_table_row_is_header(node) ? 1 : 0;
        break;
    case SMNodeLink:
    case SMNodeImage: {
        /* The label's ] follows its last child; an empty label's follows
         * the [ (after the ! of an image). */
        cmark_node *last = cmark_node_last_child(node);
        if (last) out->value1 = cmark_node_get_end_column(last) + 1;
        else out->value1 = cmark_node_get_start_column(node) + (kind == SMNodeImage ? 2 : 1);
        out->text = sm_store_string(strings, cmark_node_get_url(node));
        const char *title = cmark_node_get_title(node);
        out->value2 = title && *title ? sm_store_string(strings, title) : -1;
        break;
    }
    default:
        break;
    }
}

static int sm_append(SMTree *tree, int32_t *capacity, cmark_node *node, int32_t parent, SMStrings *strings) {
    if (tree->count == *capacity) {
        int32_t grown = *capacity * 2;
        SMNode *nodes = realloc(tree->nodes, sizeof(SMNode) * (size_t)grown);
        if (!nodes) return -1;
        tree->nodes = nodes;
        *capacity = grown;
    }
    SMNode *out = &tree->nodes[tree->count];
    memset(out, 0, sizeof(*out));
    out->kind = sm_kind(node);
    out->parent = parent;
    out->startLine = cmark_node_get_start_line(node);
    out->startColumn = cmark_node_get_start_column(node);
    out->endLine = cmark_node_get_end_line(node);
    out->endColumn = cmark_node_get_end_column(node);
    sm_values(node, out->kind, out, strings);
    if (strings->failed) return -1;
    return tree->count++;
}

SMTree *sm_parse(const char *text, size_t length, SMParseMode mode) {
    cmark_parser *parser = sm_parser(mode);
    if (!parser) return NULL;
    cmark_parser_feed(parser, text, length);
    cmark_node *root = cmark_parser_finish(parser);
    cmark_parser_free(parser);
    if (!root) return NULL;

    SMTree *tree = calloc(1, sizeof(SMTree));
    int32_t capacity = 64;
    if (tree) tree->nodes = malloc(sizeof(SMNode) * (size_t)capacity);
    if (!tree || !tree->nodes) {
        free(tree);
        cmark_node_free(root);
        return NULL;
    }
    /* Depth first, without recursion: deep quotes must not exhaust the stack. */
    int32_t stackCapacity = 64, depth = 0;
    cmark_node **nodes = malloc(sizeof(cmark_node *) * (size_t)stackCapacity);
    int32_t *indices = malloc(sizeof(int32_t) * (size_t)stackCapacity);
    SMStrings strings = {NULL, 0, 0, 0};
    int failed = !nodes || !indices;
    int32_t rootIndex = failed ? -1 : sm_append(tree, &capacity, root, -1, &strings);
    if (rootIndex < 0) failed = 1;
    cmark_node *child = failed ? NULL : cmark_node_first_child(root);
    int32_t parent = rootIndex;
    while (!failed) {
        if (child) {
            int32_t index = sm_append(tree, &capacity, child, parent, &strings);
            if (index < 0) { failed = 1; break; }
            cmark_node *first = cmark_node_first_child(child);
            if (first) {
                if (depth == stackCapacity) {
                    stackCapacity *= 2;
                    cmark_node **grownNodes = realloc(nodes, sizeof(cmark_node *) * (size_t)stackCapacity);
                    if (grownNodes) nodes = grownNodes;
                    int32_t *grownIndices = realloc(indices, sizeof(int32_t) * (size_t)stackCapacity);
                    if (grownIndices) indices = grownIndices;
                    if (!grownNodes || !grownIndices) { failed = 1; break; }
                }
                nodes[depth] = child;
                indices[depth] = parent;
                depth++;
                parent = index;
                child = first;
            } else {
                child = cmark_node_next(child);
            }
        } else if (depth > 0) {
            depth--;
            parent = indices[depth];
            child = cmark_node_next(nodes[depth]);
        } else {
            break;
        }
    }
    free(nodes);
    free(indices);
    cmark_node_free(root);
    tree->strings = strings.bytes;
    tree->stringsLength = strings.length;
    if (failed) {
        sm_tree_free(tree);
        return NULL;
    }
    return tree;
}

void sm_tree_free(SMTree *tree) {
    if (!tree) return;
    free(tree->nodes);
    free(tree->strings);
    free(tree);
}

void sm_shift(intptr_t *values, size_t count, intptr_t delta) {
    for (size_t index = 0; index < count; index++) values[index] += delta;
}
