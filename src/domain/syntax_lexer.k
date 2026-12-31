// KStudio Domain Layer: Pure-K Multi-Token Syntax Highlighter Lexer.
// Zero I/O, bounded per-line spans for 120Hz rendering, formally verified span safety.

namespace syntax_lexer;

import std;

// Mirrors ide_state::LANG_* constants so syntax_lexer.k is standalone-verifiable
const LANG_PLAIN:      i32 = 0;
const LANG_K:          i32 = 1;
const LANG_RUST:       i32 = 2;
const LANG_TS:         i32 = 3;
const LANG_PYTHON:     i32 = 4;
const LANG_JSON:       i32 = 5;
const LANG_MARKDOWN:   i32 = 6;
const LANG_SHELL:      i32 = 7;
const LANG_GO:         i32 = 8;
const LANG_C:          i32 = 9;
const LANG_JAVA:       i32 = 10;
const LANG_HTML:       i32 = 11;
const LANG_CSS:        i32 = 12;
const LANG_SQL:        i32 = 13;
const LANG_YAML:       i32 = 14;
const LANG_TOML:       i32 = 15;
const LANG_DOCKERFILE: i32 = 16;
const LANG_DIFF:       i32 = 17;
const LANG_CLOJURE:    i32 = 18;
const LANG_COFFEESCRIPT: i32 = 19;
const LANG_DOTENV:      i32 = 20;
const LANG_CSHARP:      i32 = 21;
const LANG_FSHARP:      i32 = 22;
const LANG_LUA:         i32 = 23;
const LANG_RUBY:        i32 = 24;
const LANG_DART:        i32 = 25;
const LANG_PHP:         i32 = 26;
const LANG_PERL:        i32 = 27;
const LANG_VB:          i32 = 28;
const LANG_INI:         i32 = 29;
const LANG_GROOVY:      i32 = 30;
const LANG_OBJC:        i32 = 31;
const LANG_HLSL:        i32 = 32;
const LANG_POWERSHELL:  i32 = 33;
const LANG_R:           i32 = 34;
const LANG_JULIA:       i32 = 35;
const LANG_LOG:         i32 = 36;
const LANG_LATEX:       i32 = 37;
const LANG_IPYNB:       i32 = 38;
const LANG_HANDLEBARS:  i32 = 39;
const LANG_SWIFT:       i32 = 40;
const LANG_SHADERLAB:   i32 = 41;
const LANG_PUG:         i32 = 42;
const LANG_RST:         i32 = 43;
const LANG_MAX_BUILTIN: i32 = 43;
const LANG_CUSTOM_BASE: i32 = 100;

struct DynamicGrammarRule {
    lang_id:      i32       = 0,
    line_comment: u8        = 0, // '#' or '-' or ';' or 0 for '//'
    keywords_csv: u8[..512] = "",
    types_csv:    u8[..256] = "",
}

var g_dyn_grammars: DynamicGrammarRule[>..] = [];

fn register_dynamic_grammar(lang_id: i32, line_comment: u8, keywords_csv: const u8[:], types_csv: const u8[:]) {
    if lang_id <= 0 || g_dyn_grammars.len >= 32 { return; }
    var r = DynamicGrammarRule { lang_id: lang_id, line_comment: line_comment, .. };
    let kn = if keywords_csv.len > 512 { 512 } else { keywords_csv.len };
    if kn > 0 { r.keywords_csv.append(keywords_csv[0..kn]); }
    let tn = if types_csv.len > 256 { 256 } else { types_csv.len };
    if tn > 0 { r.types_csv.append(types_csv[0..tn]); }
    for i in g_dyn_grammars.len {
        if g_dyn_grammars[i].lang_id == lang_id { g_dyn_grammars[i] = r; return; }
    }
    g_dyn_grammars.push(r);
}

fn clear_dynamic_grammars() {
    g_dyn_grammars.clear();
}

fn csv_contains_word(csv: const u8[:], word: const u8[:]) -> bool {
    if csv.len == 0 || word.len == 0 { return false; }
    var i: i64 = 0;
    while i < csv.len {
        var e = i;
        while e < csv.len && csv[e] != ',' { e += 1; }
        if e - i == word.len && csv[i..e] == word { return true; }
        i = e + 1;
    }
    return false;
}

fn clamp_lang_id(id: i32) -> i32
    ensures valid: (result >= LANG_PLAIN && result <= LANG_MAX_BUILTIN) || (result >= LANG_CUSTOM_BASE && result <= 199)
{
    if id >= LANG_CUSTOM_BASE && id <= 199 { return id; }
    if id < LANG_PLAIN || id > LANG_MAX_BUILTIN { return LANG_PLAIN; }
    return id;
}

const TOK_PLAIN:    i32 = 0;
const TOK_KEYWORD:  i32 = 1;
const TOK_TYPE:     i32 = 2;
const TOK_STRING:   i32 = 3;
const TOK_COMMENT:  i32 = 4;
const TOK_NUMBER:   i32 = 5;
const TOK_FUNCTION:  i32 = 6;
const TOK_ATTR:      i32 = 7;
const TOK_BRACKET_0: i32 = 8;
const TOK_BRACKET_1: i32 = 9;
const TOK_BRACKET_2: i32 = 10;

fn bracket_depth_token(depth: i32) -> i32
    ensures valid: result >= TOK_BRACKET_0 && result <= TOK_BRACKET_2
{
    let m = if depth < 0 { 0 } else { depth % 3 };
    if m == 0 { return TOK_BRACKET_0; }
    if m == 1 { return TOK_BRACKET_1; }
    return TOK_BRACKET_2;
}

const MAX_LINE_TOKENS: i64 = 128;

// Multi-line lexer states carried across lines
const LEX_NORMAL:        i32 = 0;
const LEX_BLOCK_COMMENT: i32 = 1;
const LEX_RAW_STRING:    i32 = 2;

struct TokenSpan {
    start: i32 = 0,
    end:   i32 = 0,
    kind:  i32 = TOK_PLAIN,
}

fn clamp_lex_state(state: i32) -> i32
    ensures valid: result >= LEX_NORMAL && result <= LEX_RAW_STRING
{
    if state == LEX_BLOCK_COMMENT { return LEX_BLOCK_COMMENT; }
    if state == LEX_RAW_STRING { return LEX_RAW_STRING; }
    return LEX_NORMAL;
}

fn transition_lex_state(cur_state: i32, enter_block: bool, exit_block: bool, toggle_raw: bool) -> i32
    requires valid_in: cur_state >= LEX_NORMAL && cur_state <= LEX_RAW_STRING
    ensures valid_out: result >= LEX_NORMAL && result <= LEX_RAW_STRING
    ensures exit_restores: !(cur_state == LEX_BLOCK_COMMENT && exit_block) || result == LEX_NORMAL
    ensures enter_sets: !(cur_state == LEX_NORMAL && enter_block && !exit_block) || result == LEX_BLOCK_COMMENT
{
    if cur_state == LEX_BLOCK_COMMENT {
        if exit_block { return LEX_NORMAL; }
        return LEX_BLOCK_COMMENT;
    }
    if cur_state == LEX_RAW_STRING {
        if toggle_raw { return LEX_NORMAL; }
        return LEX_RAW_STRING;
    }
    if enter_block && !exit_block { return LEX_BLOCK_COMMENT; }
    if toggle_raw { return LEX_RAW_STRING; }
    return LEX_NORMAL;
}

fn clamp_span_start(start: i64, line_len: i64) -> i64
    requires valid: line_len >= 0 && line_len <= 100000 && start >= -1000 && start <= 100000
    ensures bounded: result >= 0 && result <= line_len
{
    if start < 0 { return 0; }
    if start > line_len { return line_len; }
    return start;
}

fn clamp_span_end(start: i64, end: i64, line_len: i64) -> i64
    requires valid: line_len >= 0 && line_len <= 100000 && start >= 0 && start <= line_len && end >= -1000 && end <= 100000
    ensures ordered: result >= start && result <= line_len
{
    if end < start { return start; }
    if end > line_len { return line_len; }
    return end;
}

fn is_ident_start(b: u8) -> bool
    ensures exact: result == ((b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95)
{
    return (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || b == '_';
}

fn is_ident_cont(b: u8) -> bool
    ensures exact: result == ((b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95)
{
    return (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '_';
}

fn is_digit(b: u8) -> bool
    ensures exact: result == (b >= 48 && b <= 57)
{
    return b >= '0' && b <= '9';
}

fn is_keyword(word: const u8[:], lang_id: i32) -> bool {
    if word == "if" || word == "else" || word == "for" || word == "while" || word == "loop" ||
       word == "return" || word == "break" || word == "continue" || word == "match" ||
       word == "true" || word == "false" || word == "in" || word == "as" || word == "import" {
        return true;
    }
    if lang_id == LANG_K {
        return word == "fn" || word == "let" || word == "var" || word == "const" || word == "struct" ||
               word == "root" || word == "enum" || word == "namespace" || word == "extern" ||
               word == "defer" || word == "guard" || word == "requires" || word == "ensures" ||
               word == "invariant" || word == "async" || word == "await" || word == "thread_fn" ||
               word == "own";
    }
    if lang_id == LANG_RUST {
        return word == "fn" || word == "let" || word == "mut" || word == "const" || word == "struct" ||
               word == "enum" || word == "impl" || word == "trait" || word == "pub" || word == "use" ||
               word == "mod" || word == "where" || word == "async" || word == "await" || word == "self";
    }
    if lang_id == LANG_TS {
        return word == "function" || word == "const" || word == "let" || word == "var" || word == "class" ||
               word == "export" || word == "from" || word == "interface" || word == "type" ||
               word == "async" || word == "await" || word == "null" || word == "undefined";
    }
    if lang_id == LANG_PYTHON {
        return word == "def" || word == "class" || word == "from" || word == "None" || word == "True" ||
               word == "False" || word == "and" || word == "or" || word == "not" || word == "with" ||
               word == "try" || word == "except" || word == "pass" || word == "elif" || word == "lambda" ||
               word == "yield" || word == "raise" || word == "finally" || word == "global";
    }
    if lang_id == LANG_CLOJURE {
        return word == "def" || word == "defn" || word == "defmacro" || word == "fn" ||
               word == "let" || word == "if" || word == "when" || word == "cond" ||
               word == "case" || word == "do" || word == "loop" || word == "recur" ||
               word == "doseq" || word == "for" || word == "ns" || word == "require" ||
               word == "use" || word == "import" || word == "throw" || word == "try" ||
               word == "catch" || word == "finally" || word == "quote" || word == "var";
    }
    if lang_id == LANG_COFFEESCRIPT {
        return word == "class" || word == "extends" || word == "if" || word == "unless" ||
               word == "else" || word == "then" || word == "for" || word == "while" ||
               word == "until" || word == "loop" || word == "in" || word == "of" ||
               word == "is" || word == "isnt" || word == "and" || word == "or" ||
               word == "not" || word == "return" || word == "throw" || word == "try" ||
               word == "catch" || word == "finally" || word == "new" || word == "super" ||
               word == "this" || word == "import" || word == "export" || word == "from" ||
               word == "await" || word == "async" || word == "yes" || word == "no" ||
               word == "null" || word == "undefined";
    }
    if lang_id == LANG_CSHARP {
        return word == "using" || word == "namespace" || word == "class" || word == "struct" ||
               word == "interface" || word == "enum" || word == "record" || word == "public" ||
               word == "private" || word == "protected" || word == "internal" || word == "static" ||
               word == "readonly" || word == "sealed" || word == "abstract" || word == "virtual" ||
               word == "override" || word == "async" || word == "await" || word == "new" ||
               word == "return" || word == "if" || word == "else" || word == "for" ||
               word == "foreach" || word == "while" || word == "switch" || word == "case" ||
               word == "break" || word == "continue" || word == "try" || word == "catch" ||
               word == "finally" || word == "throw" || word == "null" || word == "true" ||
               word == "false" || word == "var" || word == "void" || word == "int" ||
               word == "string" || word == "bool" || word == "object";
    }
    if lang_id == LANG_FSHARP {
        return word == "let" || word == "rec" || word == "in" || word == "open" ||
               word == "module" || word == "namespace" || word == "type" || word == "match" ||
               word == "with" || word == "function" || word == "fun" || word == "if" ||
               word == "then" || word == "else" || word == "for" || word == "while" ||
               word == "do" || word == "done" || word == "yield" || word == "return" ||
               word == "mutable" || word == "use" || word == "new" || word == "member" ||
               word == "abstract" || word == "interface" || word == "inherit" || word == "null" ||
               word == "true" || word == "false";
    }
    if lang_id == LANG_LUA {
        return word == "local" || word == "function" || word == "end" || word == "if" ||
               word == "then" || word == "elseif" || word == "else" || word == "for" ||
               word == "while" || word == "repeat" || word == "until" || word == "do" ||
               word == "in" || word == "break" || word == "return" || word == "and" ||
               word == "or" || word == "not" || word == "nil" || word == "true" ||
               word == "false" || word == "goto";
    }
    if lang_id == LANG_RUBY {
        return word == "def" || word == "end" || word == "class" || word == "module" ||
               word == "if" || word == "unless" || word == "elsif" || word == "else" ||
               word == "case" || word == "when" || word == "while" || word == "until" ||
               word == "for" || word == "in" || word == "do" || word == "begin" ||
               word == "rescue" || word == "ensure" || word == "yield" || word == "return" ||
               word == "require" || word == "include" || word == "extend" || word == "attr_reader" ||
               word == "attr_writer" || word == "self" || word == "nil" || word == "true" ||
               word == "false" || word == "and" || word == "or" || word == "not";
    }
    if lang_id == LANG_DART {
        return word == "import" || word == "export" || word == "library" || word == "part" ||
               word == "class" || word == "mixin" || word == "extends" || word == "implements" ||
               word == "with" || word == "abstract" || word == "final" || word == "const" ||
               word == "late" || word == "var" || word == "dynamic" || word == "void" ||
               word == "async" || word == "await" || word == "sync" || word == "yield" ||
               word == "if" || word == "else" || word == "for" || word == "while" ||
               word == "do" || word == "switch" || word == "case" || word == "break" ||
               word == "continue" || word == "return" || word == "throw" || word == "try" ||
               word == "catch" || word == "finally" || word == "new" || word == "this" ||
               word == "true" || word == "false" || word == "null";
    }
    if lang_id == LANG_PHP {
        return word == "namespace" || word == "use" || word == "class" || word == "interface" ||
               word == "trait" || word == "extends" || word == "implements" || word == "public" ||
               word == "private" || word == "protected" || word == "static" || word == "abstract" ||
               word == "final" || word == "function" || word == "return" || word == "if" ||
               word == "else" || word == "elseif" || word == "for" || word == "foreach" ||
               word == "while" || word == "do" || word == "switch" || word == "case" ||
               word == "break" || word == "continue" || word == "try" || word == "catch" ||
               word == "throw" || word == "new" || word == "echo" || word == "yield" ||
               word == "async" || word == "true" || word == "false" || word == "null";
    }
    if lang_id == LANG_PERL {
        return word == "use" || word == "package" || word == "sub" || word == "my" ||
               word == "our" || word == "local" || word == "state" || word == "if" ||
               word == "elsif" || word == "else" || word == "unless" || word == "while" ||
               word == "until" || word == "for" || word == "foreach" || word == "continue" ||
               word == "given" || word == "when" || word == "default" || word == "return" ||
               word == "last" || word == "next" || word == "redo" || word == "die" ||
               word == "eval" || word == "require" || word == "BEGIN" || word == "END" ||
               word == "undef" || word == "defined" || word == "open" || word == "close";
    }
    if lang_id == LANG_VB {
        return word == "Imports" || word == "Module" || word == "Namespace" || word == "Class" ||
               word == "Structure" || word == "Interface" || word == "Inherits" || word == "Implements" ||
               word == "Public" || word == "Private" || word == "Protected" || word == "Friend" ||
               word == "Shared" || word == "Overrides" || word == "Function" || word == "Sub" ||
               word == "Property" || word == "Dim" || word == "As" || word == "New" ||
               word == "If" || word == "Then" || word == "Else" || word == "ElseIf" ||
               word == "For" || word == "Each" || word == "Next" || word == "While" ||
               word == "Do" || word == "Loop" || word == "Select" || word == "Case" ||
               word == "Try" || word == "Catch" || word == "Finally" || word == "Return" ||
               word == "And" || word == "Or" || word == "Not" || word == "True" || word == "False";
    }
    if lang_id == LANG_GROOVY {
        return word == "package" || word == "import" || word == "class" || word == "interface" ||
               word == "trait" || word == "extends" || word == "implements" || word == "def" ||
               word == "as" || word == "in" || word == "if" || word == "else" || word == "for" ||
               word == "while" || word == "do" || word == "switch" || word == "case" ||
               word == "break" || word == "continue" || word == "return" || word == "try" ||
               word == "catch" || word == "finally" || word == "throw" || word == "new" ||
               word == "static" || word == "final" || word == "public" || word == "private" ||
               word == "protected" || word == "synchronized" || word == "null" || word == "true" ||
               word == "false";
    }
    if lang_id == LANG_OBJC {
        return word == "@interface" || word == "@implementation" || word == "@protocol" ||
               word == "@end" || word == "@property" || word == "@synthesize" || word == "@selector" ||
               word == "class" || word == "struct" || word == "typedef" || word == "static" ||
               word == "const" || word == "void" || word == "int" || word == "return" ||
               word == "if" || word == "else" || word == "for" || word == "while" ||
               word == "switch" || word == "case" || word == "break" || word == "continue" ||
               word == "nil" || word == "YES" || word == "NO";
    }
    if lang_id == LANG_HLSL || lang_id == LANG_SHADERLAB {
        return word == "struct" || word == "cbuffer" || word == "Texture2D" || word == "SamplerState" ||
               word == "register" || word == "float" || word == "float2" || word == "float3" ||
               word == "float4" || word == "half" || word == "int" || word == "uint" ||
               word == "bool" || word == "void" || word == "return" || word == "if" ||
               word == "else" || word == "for" || word == "while" || word == "in" ||
               word == "out" || word == "inout" || word == "static" || word == "const" ||
               word == "Shader" || word == "Properties" || word == "SubShader" || word == "Pass" ||
               word == "CGPROGRAM" || word == "ENDCG";
    }
    if lang_id == LANG_POWERSHELL {
        return word == "function" || word == "filter" || word == "workflow" || word == "param" ||
               word == "begin" || word == "process" || word == "end" || word == "if" ||
               word == "elseif" || word == "else" || word == "switch" || word == "foreach" ||
               word == "for" || word == "while" || word == "do" || word == "until" ||
               word == "in" || word == "break" || word == "continue" || word == "return" ||
               word == "throw" || word == "try" || word == "catch" || word == "finally" ||
               word == "class" || word == "enum" || word == "using" || word == "trap" ||
               word == "true" || word == "false" || word == "null";
    }
    if lang_id == LANG_R {
        return word == "function" || word == "if" || word == "else" || word == "for" ||
               word == "while" || word == "repeat" || word == "next" || word == "break" ||
               word == "in" || word == "return" || word == "switch" || word == "case" ||
               word == "library" || word == "require" || word == "source" || word == "setMethod" ||
               word == "TRUE" || word == "FALSE" || word == "NULL" || word == "NA" || word == "Inf";
    }
    if lang_id == LANG_JULIA {
        return word == "module" || word == "baremodule" || word == "end" || word == "function" ||
               word == "macro" || word == "struct" || word == "mutable" || word == "abstract" ||
               word == "primitive" || word == "type" || word == "where" || word == "if" ||
               word == "elseif" || word == "else" || word == "for" || word == "while" ||
               word == "try" || word == "catch" || word == "finally" || word == "begin" ||
               word == "let" || word == "quote" || word == "return" || word == "break" ||
               word == "continue" || word == "using" || word == "import" || word == "export" ||
               word == "const" || word == "global" || word == "local" || word == "true" ||
               word == "false" || word == "nothing";
    }
    if lang_id == LANG_LOG {
        return word == "TRACE" || word == "DEBUG" || word == "INFO" || word == "NOTICE" ||
               word == "WARN" || word == "WARNING" || word == "ERROR" || word == "FATAL" ||
               word == "CRITICAL" || word == "trace" || word == "debug" || word == "info" ||
               word == "warn" || word == "error" || word == "fatal";
    }
    if lang_id == LANG_LATEX {
        return word == "documentclass" || word == "usepackage" || word == "begin" || word == "end" ||
               word == "section" || word == "subsection" || word == "chapter" || word == "paragraph" ||
               word == "textbf" || word == "textit" || word == "emph" || word == "frac" ||
               word == "sqrt" || word == "item" || word == "label" || word == "ref" ||
               word == "cite" || word == "maketitle" || word == "title" || word == "author" ||
               word == "date" || word == "caption" || word == "includegraphics";
    }
    if lang_id == LANG_HANDLEBARS {
        return word == "if" || word == "else" || word == "unless" || word == "each" ||
               word == "with" || word == "lookup" || word == "log" || word == "this";
    }
    if lang_id == LANG_SWIFT {
        return word == "import" || word == "class" || word == "struct" || word == "enum" ||
               word == "protocol" || word == "extension" || word == "func" || word == "init" ||
               word == "deinit" || word == "var" || word == "let" || word == "private" ||
               word == "internal" || word == "public" || word == "open" || word == "static" ||
               word == "final" || word == "override" || word == "if" || word == "else" ||
               word == "guard" || word == "switch" || word == "case" || word == "default" ||
               word == "for" || word == "while" || word == "repeat" || word == "in" ||
               word == "return" || word == "break" || word == "continue" || word == "throw" ||
               word == "throws" || word == "try" || word == "catch" || word == "defer" ||
               word == "async" || word == "await" || word == "nil" || word == "true" || word == "false";
    }
    if lang_id == LANG_PUG {
        return word == "doctype" || word == "html" || word == "head" || word == "body" ||
               word == "title" || word == "meta" || word == "link" || word == "script" ||
               word == "style" || word == "extends" || word == "include" || word == "block" ||
               word == "append" || word == "prepend" || word == "if" || word == "else" ||
               word == "unless" || word == "each" || word == "for" || word == "while" ||
               word == "case" || word == "when" || word == "default" || word == "mixin";
    }
    if lang_id == LANG_RST {
        return word == "section" || word == "note" || word == "warning" || word == "important" ||
               word == "tip" || word == "code" || word == "image" || word == "figure" ||
               word == "table" || word == "toctree" || word == "include" || word == "literalinclude";
    }
    if lang_id == LANG_GO {
        return word == "func" || word == "package" || word == "type" || word == "struct" || word == "interface" ||
               word == "go" || word == "defer" || word == "chan" || word == "select" || word == "case" ||
               word == "switch" || word == "default" || word == "range" || word == "var" || word == "const" ||
               word == "map" || word == "nil";
    }
    if lang_id == LANG_C {
        return word == "int" || word == "void" || word == "char" || word == "struct" || word == "enum" ||
               word == "typedef" || word == "static" || word == "extern" || word == "const" || word == "unsigned" ||
               word == "sizeof" || word == "switch" || word == "case" || word == "default" || word == "include" ||
               word == "define" || word == "class" || word == "namespace" || word == "template" || word == "nullptr";
    }
    if lang_id == LANG_JAVA {
        return word == "public" || word == "private" || word == "protected" || word == "class" || word == "interface" ||
               word == "extends" || word == "implements" || word == "static" || word == "final" || word == "void" ||
               word == "new" || word == "this" || word == "super" || word == "try" || word == "catch" ||
               word == "throw" || word == "throws" || word == "package" || word == "null";
    }
    if lang_id == LANG_SQL {
        return word == "SELECT" || word == "FROM" || word == "WHERE" || word == "INSERT" || word == "INTO" ||
               word == "UPDATE" || word == "DELETE" || word == "CREATE" || word == "TABLE" || word == "JOIN" ||
               word == "LEFT" || word == "INNER" || word == "ON" || word == "ORDER" || word == "BY" ||
               word == "GROUP" || word == "LIMIT" || word == "VALUES" || word == "AND" || word == "OR" ||
               word == "select" || word == "from" || word == "where" || word == "join" || word == "create";
    }
    if lang_id == LANG_DOCKERFILE {
        return word == "FROM" || word == "RUN" || word == "COPY" || word == "ADD" || word == "WORKDIR" ||
               word == "ENV" || word == "ARG" || word == "EXPOSE" || word == "CMD" || word == "ENTRYPOINT" ||
               word == "USER" || word == "LABEL" || word == "VOLUME";
    }
    if lang_id == LANG_CSS {
        return word == "display" || word == "position" || word == "color" || word == "background" || word == "margin" ||
               word == "padding" || word == "border" || word == "flex" || word == "grid" || word == "width" ||
               word == "height" || word == "font" || word == "opacity" || word == "transition" || word == "transform";
    }
    for i in g_dyn_grammars.len {
        if g_dyn_grammars[i].lang_id == lang_id {
            return csv_contains_word(g_dyn_grammars[i].keywords_csv[..], word);
        }
    }
    return word == "fn" || word == "let" || word == "const" || word == "struct" || word == "null";
}

fn is_dynamic_type(word: const u8[:], lang_id: i32) -> bool {
    for i in g_dyn_grammars.len {
        if g_dyn_grammars[i].lang_id == lang_id {
            return csv_contains_word(g_dyn_grammars[i].types_csv[..], word);
        }
    }
    return false;
}

fn uses_hash_comment(lang_id: i32) -> bool {
    if lang_id == LANG_PYTHON || lang_id == LANG_SHELL || lang_id == LANG_YAML ||
       lang_id == LANG_TOML || lang_id == LANG_DOCKERFILE {
        return true;
    }
    if lang_id == LANG_COFFEESCRIPT || lang_id == LANG_DOTENV || lang_id == LANG_RUBY ||
       lang_id == LANG_PERL || lang_id == LANG_INI || lang_id == LANG_POWERSHELL || lang_id == LANG_R ||
       lang_id == LANG_JULIA { return true; }
    for i in g_dyn_grammars.len {
        if g_dyn_grammars[i].lang_id == lang_id && g_dyn_grammars[i].line_comment == '#' {
            return true;
        }
    }
    return false;
}

fn is_builtin_type(word: const u8[:]) -> bool {
    return word == "i8" || word == "i16" || word == "i32" || word == "i64" ||
           word == "u8" || word == "u16" || word == "u32" || word == "u64" ||
           word == "f32" || word == "f64" || word == "bool" || word == "usize" ||
           word == "isize" || word == "str" || word == "String" || word == "Option" ||
           word == "Result" || word == "Vec" || word == "float2" || word == "float4" || word == "int2";
}

fn push_span(out: TokenSpan[>..]&, start: i64, end: i64, kind: i32, line_len: i64) {
    let s = clamp_span_start(start, line_len);
    let e = clamp_span_end(s, end, line_len);
    if e <= s { return; }
    if out.len > 0 && out[out.len - 1].kind == kind && out[out.len - 1].end == s {
        out[out.len - 1].end = e as! i32;
        return;
    }
    if out.len >= MAX_LINE_TOKENS {
        out[out.len - 1].end = e as! i32;
        return;
    }
    out.push(TokenSpan { start: s as! i32, end: e as! i32, kind: kind });
}

fn tokenize_line_stateful_depth(line: const u8[:], lang_id: i32, in_state: i32, bdepth: i32&, out: TokenSpan[>..]&) -> i32 {
    out.clear();
    var state = clamp_lex_state(in_state);
    let n = line.len;
    if n == 0 { return state; }
    if lang_id == LANG_DIFF {
        if starts_with(line, "@@") { push_span(out, 0, n, TOK_ATTR, n); }
        else if starts_with(line, "+") { push_span(out, 0, n, TOK_STRING, n); }
        else if starts_with(line, "-") { push_span(out, 0, n, TOK_KEYWORD, n); }
        else { push_span(out, 0, n, TOK_PLAIN, n); }
        return LEX_NORMAL;
    }
    if lang_id == LANG_YAML || lang_id == LANG_TOML {
        let t = trim(line);
        if starts_with(t, "#") { push_span(out, 0, n, TOK_COMMENT, n); return LEX_NORMAL; }
        if lang_id == LANG_TOML && starts_with(t, "[") { push_span(out, 0, n, TOK_TYPE, n); return LEX_NORMAL; }
    }
    if lang_id == LANG_RST && starts_with(trim(line), "..") {
        push_span(out, 0, n, TOK_COMMENT, n);
        return LEX_NORMAL;
    }
    if lang_id == LANG_MARKDOWN {
        let t = trim(line);
        if starts_with(t, "```") {
            push_span(out, 0, n, TOK_ATTR, n);
            return transition_lex_state(state, false, false, true);
        }
        if state == LEX_RAW_STRING {
            push_span(out, 0, n, TOK_STRING, n);
            return LEX_RAW_STRING;
        }
        if starts_with(t, "#") {
            push_span(out, 0, n, TOK_KEYWORD, n);
        } else {
            push_span(out, 0, n, TOK_PLAIN, n);
        }
        return LEX_NORMAL;
    }

    var i: i64 = 0;
    while i < n {
        // Continue multi-line block comment `/* ... */`
        if state == LEX_BLOCK_COMMENT {
            var j = i;
            var closed = false;
            while j < n {
                if line[j] == '*' && j + 1 < n && line[j + 1] == '/' {
                    j += 2;
                    closed = true;
                    break;
                }
                j += 1;
            }
            push_span(out, i, j, TOK_COMMENT, n);
            state = transition_lex_state(state, false, closed, false);
            i = j;
            continue;
        }
        // Continue multi-line raw/triple-quoted/template string
        if state == LEX_RAW_STRING {
            var j = i;
            var closed = false;
            if lang_id == LANG_TS {
                while j < n {
                    if line[j] == '\\' && j + 1 < n { j += 2; continue; }
                    if line[j] == '`' { j += 1; closed = true; break; }
                    j += 1;
                }
            } else {
                while j < n {
                    if line[j] == '"' && j + 2 < n && line[j + 1] == '"' && line[j + 2] == '"' {
                        j += 3;
                        closed = true;
                        break;
                    }
                    j += 1;
                }
            }
            push_span(out, i, j, TOK_STRING, n);
            state = transition_lex_state(state, false, false, closed);
            i = j;
            continue;
        }

        let b = line[i];
        if b == '{' && i + 1 < n && line[i + 1] == '{' && lang_id == LANG_HANDLEBARS {
            var j = i + 2;
            while j + 1 < n && !(line[j] == '}' && line[j + 1] == '}') { j += 1; }
            if j + 1 < n { j += 2; }
            push_span(out, i, j, TOK_ATTR, n);
            i = j;
            continue;
        }
        // Line comment (`//` for C-like/K/Rust/TS, `#` for Python/Shell)
        if b == '/' && i + 1 < n && line[i + 1] == '/' {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        // Block comment start `/* ... */`
        if b == '/' && i + 1 < n && line[i + 1] == '*' {
            var j = i + 2;
            var closed = false;
            while j < n {
                if line[j] == '*' && j + 1 < n && line[j + 1] == '/' {
                    j += 2;
                    closed = true;
                    break;
                }
                j += 1;
            }
            push_span(out, i, j, TOK_COMMENT, n);
            state = transition_lex_state(state, true, closed, false);
            i = j;
            continue;
        }
        if b == '#' && uses_hash_comment(lang_id) {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        if b == '\'' && lang_id == LANG_VB {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        if b == '%' && lang_id == LANG_LATEX {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        if b == ';' && (lang_id == LANG_CLOJURE || lang_id == LANG_INI) {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        if b == '-' && i + 1 < n && line[i + 1] == '-' && (lang_id == LANG_SQL || lang_id == LANG_LUA) {
            push_span(out, i, n, TOK_COMMENT, n);
            break;
        }
        if b == '<' && lang_id == LANG_HTML {
            var j = i + 1;
            if j < n && line[j] == '/' { j += 1; }
            while j < n && (is_ident_cont(line[j]) || line[j] == '-') { j += 1; }
            push_span(out, i, j, TOK_KEYWORD, n);
            i = j;
            continue;
        }
        // Triple-quoted raw string (`"""..."""`)
        if b == '"' && i + 2 < n && line[i + 1] == '"' && line[i + 2] == '"' {
            var j = i + 3;
            var closed = false;
            while j < n {
                if line[j] == '"' && j + 2 < n && line[j + 1] == '"' && line[j + 2] == '"' {
                    j += 3;
                    closed = true;
                    break;
                }
                j += 1;
            }
            push_span(out, i, j, TOK_STRING, n);
            if !closed { state = transition_lex_state(state, false, false, true); }
            i = j;
            continue;
        }
        // TS/JS template literal (`` `...` ``)
        if b == '`' && lang_id == LANG_TS {
            var j = i + 1;
            var closed = false;
            while j < n {
                if line[j] == '\\' && j + 1 < n { j += 2; continue; }
                if line[j] == '`' { j += 1; closed = true; break; }
                j += 1;
            }
            push_span(out, i, j, TOK_STRING, n);
            if !closed { state = transition_lex_state(state, false, false, true); }
            i = j;
            continue;
        }
        // Decorator / attribute (`@Foo`)
        if b == '@' && i + 1 < n && is_ident_start(line[i + 1]) {
            var j = i + 2;
            while j < n && is_ident_cont(line[j]) { j += 1; }
            push_span(out, i, j, TOK_ATTR, n);
            i = j;
            continue;
        }
        // String / char literal
        if b == '"' || b == '\'' {
            let q = b;
            var j = i + 1;
            while j < n {
                if line[j] == '\\' && j + 1 < n {
                    j += 2;
                    continue;
                }
                if line[j] == q {
                    j += 1;
                    break;
                }
                j += 1;
            }
            // In JSON, keys before ':' get attribute/type color
            var skind = TOK_STRING;
            if lang_id == LANG_JSON || lang_id == LANG_IPYNB {
                var k = j;
                while k < n && line[k] == ' ' { k += 1; }
                if k < n && line[k] == ':' { skind = TOK_ATTR; }
            }
            push_span(out, i, j, skind, n);
            i = j;
            continue;
        }
        // Numeric literal
        if is_digit(b) {
            var j = i + 1;
            while j < n && (is_ident_cont(line[j]) || line[j] == '.') { j += 1; }
            push_span(out, i, j, TOK_NUMBER, n);
            i = j;
            continue;
        }
        // Identifier / keyword / type / function call
        if is_ident_start(b) {
            var j = i + 1;
            while j < n && is_ident_cont(line[j]) { j += 1; }
            let word = line[i..j];
            var kind = TOK_PLAIN;
            if is_keyword(word, lang_id) {
                kind = TOK_KEYWORD;
            } else if is_builtin_type(word) || is_dynamic_type(word, lang_id) || (b >= 'A' && b <= 'Z') {
                kind = TOK_TYPE;
            } else if j < n && (line[j] == '(' || line[j] == '!') {
                kind = TOK_FUNCTION;
            } else if (lang_id == LANG_YAML || lang_id == LANG_TOML || lang_id == LANG_DOTENV || lang_id == LANG_INI) &&
                      j < n && (line[j] == ':' || line[j] == '=') {
                kind = TOK_ATTR;
            }
            push_span(out, i, j, kind, n);
            i = j;
            continue;
        }
        // Bracket pair colorization (3-color cycling depth for (), {}, [])
        if b == '(' || b == '{' || b == '[' {
            push_span(out, i, i + 1, bracket_depth_token(bdepth), n);
            if bdepth < 64 { bdepth += 1; }
            i += 1;
            continue;
        }
        if b == ')' || b == '}' || b == ']' {
            if bdepth > 0 { bdepth -= 1; }
            push_span(out, i, i + 1, bracket_depth_token(bdepth), n);
            i += 1;
            continue;
        }
        // Plain punctuation / whitespace run
        var j = i + 1;
        while j < n {
            let c = line[j];
            if is_ident_start(c) || is_digit(c) || c == '"' || c == '\'' || c == '@' ||
               c == '(' || c == ')' || c == '{' || c == '}' || c == '[' || c == ']' ||
               (c == '`' && lang_id == LANG_TS) ||
               (c == '/' && j + 1 < n && (line[j + 1] == '/' || line[j + 1] == '*')) ||
               (c == '#' && uses_hash_comment(lang_id)) ||
               (c == '\'' && lang_id == LANG_VB) ||
               (c == ';' && (lang_id == LANG_CLOJURE || lang_id == LANG_INI)) ||
               (c == '%' && lang_id == LANG_LATEX) ||
               (c == ';' && lang_id == LANG_CLOJURE) ||
               (c == '<' && lang_id == LANG_HTML) ||
               (c == '-' && j + 1 < n && line[j + 1] == '-' && (lang_id == LANG_SQL || lang_id == LANG_LUA)) {
                break;
            }
            j += 1;
        }
        push_span(out, i, j, TOK_PLAIN, n);
        i = j;
    }
    return state;
}

fn tokenize_line_stateful(line: const u8[:], lang_id: i32, in_state: i32, out: TokenSpan[>..]&) -> i32 {
    var bd: i32 = 0;
    return tokenize_line_stateful_depth(line, lang_id, in_state, bd, out);
}

fn tokenize_line(line: const u8[:], lang_id: i32, out: TokenSpan[>..]&) {
    let _ = tokenize_line_stateful(line, lang_id, LEX_NORMAL, out);
}
