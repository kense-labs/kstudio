namespace preferences;

import std;

const COUNT: i64 = 45;
const BRACKET_PAIRS: i64 = 0;
const QUOTE_PAIRS: i64 = 1;
const DELETE_PAIRS: i64 = 2;
const SKIP_CLOSING: i64 = 3;
const AUTO_INDENT: i64 = 4;
const INSERT_SPACES: i64 = 5;
const EXPAND_SNIPPETS: i64 = 6;
const TRIGGER_SUGGEST: i64 = 7;
const ACCEPT_ENTER: i64 = 8;
const INLINE_SUGGEST: i64 = 9;
const PARAMETER_HINTS: i64 = 10;
const LSP_INLAY_ENABLED: i64 = 11;
const SEMANTIC_COLORS: i64 = 12;
const HOVER_ENABLED: i64 = 13;
const STICKY_SCROLL: i64 = 14;
const LINE_HIGHLIGHT: i64 = 15;
const MATCH_BRACKETS: i64 = 16;
const INDENT_GUIDES: i64 = 17;
const FOLD_CONTROLS: i64 = 18;
const COLOR_SWATCHES: i64 = 19;
const CURSOR_BLINK: i64 = 20;
const MIDDLE_SCROLL: i64 = 21;
const GIT_MARKS: i64 = 22;
const TAB_FOCUS_MODE: i64 = 23;
const TERMINAL_BLINK: i64 = 24;
const TERMINAL_LINKS: i64 = 25;
const OUTLINE_EXPANDED: i64 = 26;
const TIMELINE_EXPANDED: i64 = 27;
const SEARCH_MATCH_CASE: i64 = 28;
const SEARCH_WHOLE_WORD: i64 = 29;
const SEARCH_REGEX: i64 = 30;
const SEARCH_PRESERVE_CASE: i64 = 31;
const SEARCH_ONLY_OPEN_ED: i64 = 32;
const SEARCH_USE_EXCLUDES: i64 = 33;
const SEARCH_LIST_MODE: i64 = 34;
const DIFF_SIDE_BY_SIDE: i64 = 35;
const DIFF_HIDE_UNCHANGED: i64 = 36;
const DIFF_IGNORE_WS: i64 = 37;
const PROBLEMS_SHOW_ERRORS: i64 = 38;
const PROBLEMS_SHOW_WARNINGS: i64 = 39;
const PROBLEMS_TABLE_MODE: i64 = 40;

const REINDENT_PASTE: i64 = 41;
const TIMELINE_LOCAL: i64 = 42;
const TIMELINE_GIT: i64 = 43;
const COMMIT_HASHES: i64 = 44;

fn key(id: i64) -> const u8[:] {
    if id == BRACKET_PAIRS { return "editor.autoClosingBrackets"; }
    if id == QUOTE_PAIRS { return "editor.autoClosingQuotes"; }
    if id == DELETE_PAIRS { return "editor.autoClosingDelete"; }
    if id == SKIP_CLOSING { return "editor.autoClosingOvertype"; }
    if id == AUTO_INDENT { return "editor.autoIndent"; }
    if id == INSERT_SPACES { return "editor.insertSpaces"; }
    if id == EXPAND_SNIPPETS { return "editor.tabCompletion"; }
    if id == TRIGGER_SUGGEST { return "editor.suggestOnTriggerCharacters"; }
    if id == ACCEPT_ENTER { return "editor.acceptSuggestionOnEnter"; }
    if id == INLINE_SUGGEST { return "editor.inlineSuggest.enabled"; }
    if id == PARAMETER_HINTS { return "editor.parameterHints.enabled"; }
    if id == LSP_INLAY_ENABLED { return "editor.inlayHints.enabled"; }
    if id == SEMANTIC_COLORS { return "editor.semanticHighlighting.enabled"; }
    if id == HOVER_ENABLED { return "editor.hover.enabled"; }
    if id == STICKY_SCROLL { return "editor.stickyScroll.enabled"; }
    if id == LINE_HIGHLIGHT { return "editor.renderLineHighlight"; }
    if id == MATCH_BRACKETS { return "editor.matchBrackets"; }
    if id == INDENT_GUIDES { return "editor.guides.indentation"; }
    if id == FOLD_CONTROLS { return "editor.showFoldingControls"; }
    if id == COLOR_SWATCHES { return "editor.colorDecorators"; }
    if id == CURSOR_BLINK { return "editor.cursorBlinking"; }
    if id == MIDDLE_SCROLL { return "editor.scrollOnMiddleClick"; }
    if id == GIT_MARKS { return "scm.diffDecorations"; }
    if id == TAB_FOCUS_MODE { return "editor.tabFocusMode"; }
    if id == TERMINAL_BLINK { return "terminal.integrated.cursorBlinking"; }
    if id == TERMINAL_LINKS { return "terminal.integrated.enableFileLinks"; }
    if id == OUTLINE_EXPANDED { return "explorer.outlineExpanded"; }
    if id == TIMELINE_EXPANDED { return "explorer.timelineExpanded"; }
    if id == SEARCH_MATCH_CASE { return "search.matchCase"; }
    if id == SEARCH_WHOLE_WORD { return "search.wholeWord"; }
    if id == SEARCH_REGEX { return "search.useRegex"; }
    if id == SEARCH_PRESERVE_CASE { return "search.preserveCase"; }
    if id == SEARCH_ONLY_OPEN_ED { return "search.onlyOpenEditors"; }
    if id == SEARCH_USE_EXCLUDES { return "search.useExcludes"; }
    if id == SEARCH_LIST_MODE { return "search.listView"; }
    if id == DIFF_SIDE_BY_SIDE { return "diffEditor.renderSideBySide"; }
    if id == DIFF_HIDE_UNCHANGED { return "diffEditor.hideUnchangedRegions.enabled"; }
    if id == DIFF_IGNORE_WS { return "diffEditor.ignoreWhitespace"; }
    if id == PROBLEMS_SHOW_ERRORS { return "problems.showErrors"; }
    if id == PROBLEMS_SHOW_WARNINGS { return "problems.showWarnings"; }
    if id == PROBLEMS_TABLE_MODE { return "problems.tableView"; }
    if id == REINDENT_PASTE { return "editor.reindentOnPaste"; }
    if id == TIMELINE_LOCAL { return "timeline.showLocalHistory"; }
    if id == TIMELINE_GIT { return "timeline.showGitHistory"; }
    if id == COMMIT_HASHES { return "git.graph.showCommitHash"; }
    return "";
}

fn default_on(id: i64) -> bool {
    if id == TIMELINE_LOCAL { return true; }
    if id == TIMELINE_GIT { return true; }
    if id == COMMIT_HASHES { return true; }
    if id == BRACKET_PAIRS { return true; }
    if id == QUOTE_PAIRS { return true; }
    if id == DELETE_PAIRS { return true; }
    if id == SKIP_CLOSING { return true; }
    if id == AUTO_INDENT { return true; }
    if id == INSERT_SPACES { return true; }
    if id == EXPAND_SNIPPETS { return true; }
    if id == TRIGGER_SUGGEST { return true; }
    if id == ACCEPT_ENTER { return true; }
    if id == INLINE_SUGGEST { return true; }
    if id == PARAMETER_HINTS { return true; }
    if id == LSP_INLAY_ENABLED { return true; }
    if id == SEMANTIC_COLORS { return true; }
    if id == HOVER_ENABLED { return true; }
    if id == STICKY_SCROLL { return true; }
    if id == LINE_HIGHLIGHT { return true; }
    if id == MATCH_BRACKETS { return true; }
    if id == INDENT_GUIDES { return true; }
    if id == FOLD_CONTROLS { return true; }
    if id == COLOR_SWATCHES { return true; }
    if id == CURSOR_BLINK { return true; }
    if id == MIDDLE_SCROLL { return true; }
    if id == GIT_MARKS { return true; }
    if id == TERMINAL_BLINK { return true; }
    if id == TERMINAL_LINKS { return true; }
    if id == SEARCH_USE_EXCLUDES { return true; }
    if id == DIFF_SIDE_BY_SIDE { return true; }
    if id == PROBLEMS_SHOW_ERRORS { return true; }
    if id == PROBLEMS_SHOW_WARNINGS { return true; }
    return false;
}

fn section_id(id: i64) -> i32 {
    if id == REINDENT_PASTE { return 1; }
    if id == TIMELINE_LOCAL { return 2; }
    if id == TIMELINE_GIT { return 2; }
    if id == COMMIT_HASHES { return 2; }
    if id == BRACKET_PAIRS { return 1; }
    if id == QUOTE_PAIRS { return 1; }
    if id == DELETE_PAIRS { return 1; }
    if id == SKIP_CLOSING { return 1; }
    if id == AUTO_INDENT { return 1; }
    if id == INSERT_SPACES { return 1; }
    if id == EXPAND_SNIPPETS { return 1; }
    if id == TRIGGER_SUGGEST { return 1; }
    if id == ACCEPT_ENTER { return 1; }
    if id == INLINE_SUGGEST { return 1; }
    if id == PARAMETER_HINTS { return 1; }
    if id == LSP_INLAY_ENABLED { return 1; }
    if id == SEMANTIC_COLORS { return 1; }
    if id == HOVER_ENABLED { return 1; }
    if id == STICKY_SCROLL { return 1; }
    if id == LINE_HIGHLIGHT { return 1; }
    if id == MATCH_BRACKETS { return 1; }
    if id == INDENT_GUIDES { return 1; }
    if id == FOLD_CONTROLS { return 1; }
    if id == COLOR_SWATCHES { return 1; }
    if id == CURSOR_BLINK { return 1; }
    if id == MIDDLE_SCROLL { return 1; }
    if id == GIT_MARKS { return 1; }
    if id == TAB_FOCUS_MODE { return 1; }
    if id == TERMINAL_BLINK { return 3; }
    if id == TERMINAL_LINKS { return 3; }
    if id == OUTLINE_EXPANDED { return 2; }
    if id == TIMELINE_EXPANDED { return 2; }
    if id == SEARCH_MATCH_CASE { return 2; }
    if id == SEARCH_WHOLE_WORD { return 2; }
    if id == SEARCH_REGEX { return 2; }
    if id == SEARCH_PRESERVE_CASE { return 2; }
    if id == SEARCH_ONLY_OPEN_ED { return 2; }
    if id == SEARCH_USE_EXCLUDES { return 2; }
    if id == SEARCH_LIST_MODE { return 2; }
    if id == DIFF_SIDE_BY_SIDE { return 2; }
    if id == DIFF_HIDE_UNCHANGED { return 2; }
    if id == DIFF_IGNORE_WS { return 2; }
    if id == PROBLEMS_SHOW_ERRORS { return 2; }
    if id == PROBLEMS_SHOW_WARNINGS { return 2; }
    if id == PROBLEMS_TABLE_MODE { return 2; }
    return 0;
}

fn title(id: i64, zh: bool) -> const u8[:] {
    if id == REINDENT_PASTE { return if zh { "粘贴时调整缩进" } else { "Reindent on paste" }; }
    if id == TIMELINE_LOCAL { return if zh { "本地历史" } else { "Local history" }; }
    if id == TIMELINE_GIT { return if zh { "Git 历史" } else { "Git history" }; }
    if id == COMMIT_HASHES { return if zh { "提交哈希" } else { "Commit hashes" }; }
    if id == BRACKET_PAIRS { return if zh { "自动闭合括号" } else { "Auto-close brackets" }; }
    if id == QUOTE_PAIRS { return if zh { "自动闭合引号" } else { "Auto-close quotes" }; }
    if id == DELETE_PAIRS { return if zh { "成对删除" } else { "Delete pairs" }; }
    if id == SKIP_CLOSING { return if zh { "跳过右括号和引号" } else { "Skip closing characters" }; }
    if id == AUTO_INDENT { return if zh { "自动缩进" } else { "Auto indent" }; }
    if id == INSERT_SPACES { return if zh { "使用空格缩进" } else { "Insert spaces" }; }
    if id == EXPAND_SNIPPETS { return if zh { "Tab 展开代码片段" } else { "Tab completion" }; }
    if id == TRIGGER_SUGGEST { return if zh { "输入时触发建议" } else { "Trigger suggestions" }; }
    if id == ACCEPT_ENTER { return if zh { "回车接受补全" } else { "Accept on Enter" }; }
    if id == INLINE_SUGGEST { return if zh { "行内建议" } else { "Inline suggestions" }; }
    if id == PARAMETER_HINTS { return if zh { "参数信息" } else { "Parameter information" }; }
    if id == LSP_INLAY_ENABLED { return if zh { "内嵌提示" } else { "Inlay hints" }; }
    if id == SEMANTIC_COLORS { return if zh { "语义高亮" } else { "Semantic highlighting" }; }
    if id == HOVER_ENABLED { return if zh { "悬停提示" } else { "Hover information" }; }
    if id == STICKY_SCROLL { return if zh { "粘性滚动" } else { "Sticky lines" }; }
    if id == LINE_HIGHLIGHT { return if zh { "高亮当前行" } else { "Highlight current line" }; }
    if id == MATCH_BRACKETS { return if zh { "匹配括号高亮" } else { "Matching brackets" }; }
    if id == INDENT_GUIDES { return if zh { "缩进参考线" } else { "Indent guides" }; }
    if id == FOLD_CONTROLS { return if zh { "代码折叠控件" } else { "Folding controls" }; }
    if id == COLOR_SWATCHES { return if zh { "颜色预览" } else { "Color previews" }; }
    if id == CURSOR_BLINK { return if zh { "编辑器光标闪烁" } else { "Blink caret" }; }
    if id == MIDDLE_SCROLL { return if zh { "中键滚动" } else { "Middle-click scrolling" }; }
    if id == GIT_MARKS { return if zh { "Git 更改标记" } else { "Git change markers" }; }
    if id == TAB_FOCUS_MODE { return if zh { "Tab 移动焦点" } else { "Tab moves focus" }; }
    if id == TERMINAL_BLINK { return if zh { "终端光标闪烁" } else { "Blink terminal cursor" }; }
    if id == TERMINAL_LINKS { return if zh { "终端链接" } else { "Terminal links" }; }
    if id == OUTLINE_EXPANDED { return if zh { "资源管理器大纲" } else { "Explorer outline" }; }
    if id == TIMELINE_EXPANDED { return if zh { "资源管理器时间线" } else { "Explorer timeline" }; }
    if id == SEARCH_MATCH_CASE { return if zh { "搜索区分大小写" } else { "Match case" }; }
    if id == SEARCH_WHOLE_WORD { return if zh { "搜索全字匹配" } else { "Match whole words" }; }
    if id == SEARCH_REGEX { return if zh { "正则表达式搜索" } else { "Regular expressions" }; }
    if id == SEARCH_PRESERVE_CASE { return if zh { "替换保留大小写" } else { "Preserve case" }; }
    if id == SEARCH_ONLY_OPEN_ED { return if zh { "仅搜索打开的文件" } else { "Search open editors" }; }
    if id == SEARCH_USE_EXCLUDES { return if zh { "使用搜索排除规则" } else { "Apply search exclusions" }; }
    if id == SEARCH_LIST_MODE { return if zh { "列表显示搜索结果" } else { "Search list view" }; }
    if id == DIFF_SIDE_BY_SIDE { return if zh { "并排显示差异" } else { "Side-by-side diff" }; }
    if id == DIFF_HIDE_UNCHANGED { return if zh { "隐藏未变化区域" } else { "Hide unchanged regions" }; }
    if id == DIFF_IGNORE_WS { return if zh { "差异忽略空白" } else { "Ignore whitespace" }; }
    if id == PROBLEMS_SHOW_ERRORS { return if zh { "问题面板显示错误" } else { "Show errors" }; }
    if id == PROBLEMS_SHOW_WARNINGS { return if zh { "问题面板显示警告" } else { "Show warnings" }; }
    if id == PROBLEMS_TABLE_MODE { return if zh { "问题面板表格视图" } else { "Problems table" }; }
    return "";
}

fn description(id: i64, zh: bool) -> const u8[:] {
    if id == REINDENT_PASTE { return if zh { "粘贴多行文本时按当前缩进对齐。" } else { "Align multiline text with the current indentation." }; }
    if id == TIMELINE_LOCAL { return if zh { "在时间线中显示本地版本。" } else { "Include saved local versions in the timeline." }; }
    if id == TIMELINE_GIT { return if zh { "在时间线中显示当前文件的 Git 提交。" } else { "Include commits for the current file in the timeline." }; }
    if id == COMMIT_HASHES { return if zh { "在源代码管理图中显示简短的提交哈希。" } else { "Show abbreviated hashes in the source control graph." }; }
    if id == BRACKET_PAIRS { return if zh { "输入左括号时补齐对应的右括号。" } else { "Insert a matching bracket when typing an opening bracket." }; }
    if id == QUOTE_PAIRS { return if zh { "输入单引号、双引号或反引号时自动补齐。" } else { "Complete single quotes, double quotes and backticks." }; }
    if id == DELETE_PAIRS { return if zh { "在空括号或引号中退格时同时删除两边。" } else { "Backspace between empty delimiters removes both." }; }
    if id == SKIP_CLOSING { return if zh { "输入已有的闭合字符时将光标移到它后面。" } else { "Move past a matching closing character already present." }; }
    if id == AUTO_INDENT { return if zh { "换行时保留缩进，在左花括号后增加一级缩进。" } else { "Carry indentation to a new line and indent after opening braces." }; }
    if id == INSERT_SPACES { return if zh { "Tab 和新增缩进使用空格，关闭后使用制表符。" } else { "Use spaces for Tab and new indentation. Turn off for hard tabs." }; }
    if id == EXPAND_SNIPPETS { return if zh { "用 Tab 展开匹配的代码片段。" } else { "Expand matching snippets with Tab." }; }
    if id == TRIGGER_SUGGEST { return if zh { "输入点号或冒号后显示补全，仍可手动触发。" } else { "Show completions after a dot or colon. Manual completion stays available." }; }
    if id == ACCEPT_ENTER { return if zh { "用回车接受选中建议，关闭后仍可用 Tab。" } else { "Use Enter to accept a suggestion. Tab remains available." }; }
    if id == INLINE_SUGGEST { return if zh { "在代码中预览补全建议的剩余部分。" } else { "Preview the remainder of a completion in the editor." }; }
    if id == PARAMETER_HINTS { return if zh { "输入左圆括号或逗号后请求函数签名。" } else { "Request signature help after an opening parenthesis or comma." }; }
    if id == LSP_INLAY_ENABLED { return if zh { "显示语言服务器提供的内嵌提示。" } else { "Show hints supplied by the language server." }; }
    if id == SEMANTIC_COLORS { return if zh { "可用时使用语言服务器提供的语义着色。" } else { "Use semantic tokens from the language server when available." }; }
    if id == HOVER_ENABLED { return if zh { "悬停时显示诊断信息和符号说明。" } else { "Show diagnostic and symbol information on hover." }; }
    if id == STICKY_SCROLL { return if zh { "滚动时在顶部固定当前作用域声明。" } else { "Keep enclosing declarations above the visible code." }; }
    if id == LINE_HIGHLIGHT { return if zh { "突出显示当前编辑器中光标所在行。" } else { "Highlight the caret line in the focused editor." }; }
    if id == MATCH_BRACKETS { return if zh { "高亮光标处括号的配对字符。" } else { "Highlight the bracket matching the caret position." }; }
    if id == INDENT_GUIDES { return if zh { "为行首空格缩进绘制参考线。" } else { "Draw guides for leading spaces." }; }
    if id == FOLD_CONTROLS { return if zh { "显示折叠箭头，已折叠的区块始终可展开。" } else { "Show folding arrows. Collapsed sections can always be reopened." }; }
    if id == COLOR_SWATCHES { return if zh { "光标移到十六进制颜色值时显示色块。" } else { "Show a swatch at a hexadecimal color under the caret." }; }
    if id == CURSOR_BLINK { return if zh { "未开启减少动效时让编辑器光标闪烁。" } else { "Animate the editor caret unless reduced motion is enabled." }; }
    if id == MIDDLE_SCROLL { return if zh { "使用鼠标中键启动自动滚动。" } else { "Start automatic scrolling with the middle mouse button." }; }
    if id == GIT_MARKS { return if zh { "在编辑器行号旁显示 Git 更改。" } else { "Show changed lines in the editor gutter." }; }
    if id == TAB_FOCUS_MODE { return if zh { "Tab 在控件间移动焦点，停用编辑器缩进快捷键。" } else { "Use Tab to move between controls instead of indenting text." }; }
    if id == TERMINAL_BLINK { return if zh { "让当前终端的光标闪烁。" } else { "Animate the cursor in the focused terminal." }; }
    if id == TERMINAL_LINKS { return if zh { "识别终端输出中可点击的链接。" } else { "Detect clickable links in terminal output." }; }
    if id == OUTLINE_EXPANDED { return if zh { "展开当前文件的大纲。" } else { "Expand the outline for the active document." }; }
    if id == TIMELINE_EXPANDED { return if zh { "展开当前文件的历史记录。" } else { "Expand the history of the active file." }; }
    if id == SEARCH_MATCH_CASE { return if zh { "工作区搜索区分大小写。" } else { "Match upper and lower case in workspace searches." }; }
    if id == SEARCH_WHOLE_WORD { return if zh { "工作区搜索只匹配完整单词。" } else { "Match whole words in workspace searches." }; }
    if id == SEARCH_REGEX { return if zh { "将工作区查询作为正则表达式。" } else { "Interpret the search query as a regular expression." }; }
    if id == SEARCH_PRESERVE_CASE { return if zh { "工作区替换时保留原有大小写。" } else { "Preserve letter case during workspace replacements." }; }
    if id == SEARCH_ONLY_OPEN_ED { return if zh { "工作区搜索只检查打开的文件。" } else { "Limit workspace searches to open documents." }; }
    if id == SEARCH_USE_EXCLUDES { return if zh { "搜索时遵循忽略和排除规则。" } else { "Respect ignore and exclusion rules during search." }; }
    if id == SEARCH_LIST_MODE { return if zh { "将搜索结果显示为平铺列表。" } else { "Show a flat list instead of grouping matches by file." }; }
    if id == DIFF_SIDE_BY_SIDE { return if zh { "在两列中对比更改。" } else { "Compare changes in two columns." }; }
    if id == DIFF_HIDE_UNCHANGED { return if zh { "折叠差异视图中的大段未更改文本。" } else { "Fold long unchanged sections of a diff." }; }
    if id == DIFF_IGNORE_WS { return if zh { "比较暂存区或工作树时忽略空白更改。" } else { "Ignore whitespace in working tree and staged Git comparisons." }; }
    if id == PROBLEMS_SHOW_ERRORS { return if zh { "在问题面板中列出错误。" } else { "Include errors in the Problems panel." }; }
    if id == PROBLEMS_SHOW_WARNINGS { return if zh { "在问题面板中列出警告。" } else { "Include warnings in the Problems panel." }; }
    if id == PROBLEMS_TABLE_MODE { return if zh { "使用表格展示诊断信息。" } else { "Display diagnostics as a table." }; }
    return "";
}

fn lookup(name: const u8[:]) -> i64 {
    for id in COUNT { if name == key(id) { return id; } }
    return -1;
}

fn hover_delay(ms: i64) -> i64
    ensures delay_bounds: result >= 0 && result <= 5000
    ensures valid_delay: ms < 0 || ms > 5000 || result == ms
    ensures default_delay: (ms >= 0 && ms <= 5000) || result == 380
{
    return if ms < 0 || ms > 5000 { 380 } else { ms };
}

fn terminal_size(px: i64) -> i64
    ensures size_bounds: result == 0 || (result >= 10 && result <= 24)
    ensures valid_size: px < 10 || px > 24 || result == px
    ensures default_size: (px >= 10 && px <= 24) || result == 0
{
    return if px >= 10 && px <= 24 { px } else { 0 };
}
