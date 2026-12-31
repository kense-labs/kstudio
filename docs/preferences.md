# KStudio settings reference

Use the gear menu to open Advanced Settings and search by ID. The User tab writes profile preferences to `desktop.json`. The Workspace tab writes project overrides to `.kstudio/settings.json`. User-only rows remain marked **User** on the Workspace tab. The settings editor shows the active editor values, which can include workspace overrides.

## Editor and terminal

The following settings support both scopes. Workspace files can use comments and trailing commas. On load, project settings take precedence over profile values. KStudio reads project files in the order `.vscode`, `.vsrustium`, `.rscode`, `.kstudio`. Editing one project value leaves unrelated inherited values absent. Reset sets an explicit default in the selected scope.

| Setting ID | Default | Effect and constraints |
| --- | --- | --- |
| `editor.fontSize` | 14 | Editor text size from 11 to 22 px |
| `editor.tabSize` | 4 | Tab and indent width of 2, 4 or 8 spaces |
| `editor.lineNumbers` | on | Off, on or relative, also stored as 0, 1 or 2 |
| `editor.wordWrap` | false | Wrap long lines in the editor viewport |
| `editor.minimap.enabled` | true | Show the code overview |
| `editor.formatOnSave` | false | Request formatting on explicit save when a formatter is available |
| `files.autoSave` | off | Use afterDelay for unmodified-on-disk, writable named files. Boolean values are also accepted |
| `files.autoSaveDelay` | 1000 | Milliseconds since the last edit to each file, from 100 to 10000. The UI offers 500, 1000, 2000 and 5000 |
| `breadcrumbs.enabled` | true | Show the editor path |
| `workbench.iconTheme` | material-icon-theme | Installed icon theme ID or null to disable icons |
| `terminal.integrated.shell` | /bin/zsh | Applies to new terminals. Project shell overrides require a trusted workspace |

## Profile settings

| Setting ID | Default | Effect |
| --- | --- | --- |
| `workbench.colorTheme` | system | Follow the system, or pin light or dark |
| `window.zoomPercent` | 100 | Full interface scale from 80 to 150 percent |
| `window.density.layout` | 0 | Floating cards (0) or compact (1) |
| `workbench.keymap` | idea | IDEA or vscode preset. Overrides in keybindings.json take priority |
| `workbench.editor.useModal` | true | Open settings in a modal or a tab |
| `workbench.sideBar.hoverPeek` | true | Preview a collapsed sidebar on hover |
| `workbench.reduceMotion` | false | Reduce animated transitions |
| `workbench.startupEditor` | true | Show the welcome tab at startup |
| `explorer.showOpenEditors` | false | List open files when present in Explorer |
| `notifications.doNotDisturb` | false | Suppress non-error notification banners |
| `update.autoCheck` | true | Enable periodic release checks unless disabled by the environment |
| `workbench.statusBar.branch` | true | Branch and sync when Git information exists |
| `workbench.statusBar.problems` | true | Error and warning counts |
| `workbench.statusBar.run` | true | Run and K toolchain status |
| `workbench.statusBar.indentation` | true | Indentation for the active editor |
| `workbench.statusBar.encoding` | true | File encoding |
| `workbench.statusBar.eol` | true | Line endings |
| `workbench.statusBar.language` | true | Language mode |

Settings JSON accepts the IDs above and existing desktop field names. For example, `editor.fontSize` maps to `editor_font_size`. The desktop writer normalizes aliases to its existing storage keys. Preserve the numeric profile version of 1. The three controls below use separate storage mappings.

| Setting ID | Storage | Effect |
| --- | --- | --- |
| `application.language` | zh, lang_manual, displayLocale | Built-in languages and installed language packs |
| `workbench.sideBar.location` | sidebar_on_right | Dock the activity bar and sidebar together |
| `workbench.statusBar.visible` | status_bar_visible | Show the status bar without clearing individual item choices |
| `workbench.panel.alignment` | panel_align | Align the bottom panel (`center`, `left`, `right`, or `justify`) |

Sidebar position and status bar visibility belong to the saved workspace layout. Display language belongs to the profile. Keyboard shortcut assignments have their own editor. The K toolchain section is informational.

## Input, assistance and panel preferences

These are user settings in desktop.json. The setting identifiers follow familiar VS Code names where applicable. KStudio uses boolean policies for assisted editing. Importing the full VS Code enum vocabulary or JetBrains XML schemes is outside this format. Search, outline, timeline, diff and problems toolbar controls update the same values. File-specific commands and temporarily expanded diff regions remain local to the current view.

| Setting ID | Default | Effect and constraints |
| --- | --- | --- |
| `editor.hover.delay` | 380 | Time before a symbol hover request, 0–5000 ms |
| `editor.stickyScroll.maxLineCount` | 3 | Maximum enclosing scopes shown in sticky scroll, 1–3 lines |
| `terminal.integrated.fontSize` | 0 | Automatic 12.5 px or an integer from 10 to 24 px. Updates PTY geometry and selection measurements |
| `terminal.integrated.defaultProfile` | "" | Named profile from `terminal.integrated.profiles.osx` or `terminal.integrated.profiles.linux` for new interactive terminals; does not alter build tasks |
| `editor.inspectionProfile` | "" | Named profile from `editor.inspectionProfiles` to override or hide LSP diagnostics by code |
| `editor.autoClosingBrackets` | true | Insert a matching bracket when typing an opening bracket. |
| `editor.autoClosingQuotes` | true | Complete single quotes, double quotes and backticks. |
| `editor.autoClosingDelete` | true | Backspace between empty delimiters removes both. |
| `editor.autoClosingOvertype` | true | Move past a matching closing character already present. |
| `editor.autoIndent` | true | Carry indentation to a new line and indent after opening braces. |
| `editor.insertSpaces` | true | Use spaces for Tab and new indentation. Turn off for hard tabs. |
| `editor.tabCompletion` | true | Expand matching snippets with Tab. |
| `editor.suggestOnTriggerCharacters` | true | Show completions after a dot or colon. Manual completion stays available. |
| `editor.acceptSuggestionOnEnter` | true | Use Enter to accept a suggestion. Tab remains available. |
| `editor.inlineSuggest.enabled` | true | Preview the remainder of a completion in the editor. |
| `editor.parameterHints.enabled` | true | Request signature help after an opening parenthesis or comma. |
| `editor.inlayHints.enabled` | true | Show hints supplied by the language server. |
| `editor.semanticHighlighting.enabled` | true | Use semantic tokens from the language server when available. |
| `editor.hover.enabled` | true | Show diagnostic and symbol information on hover. |
| `editor.stickyScroll.enabled` | true | Keep enclosing declarations above the visible code. |
| `editor.renderLineHighlight` | true | Highlight the caret line in the focused editor. |
| `editor.matchBrackets` | true | Highlight the bracket matching the caret position. |
| `editor.guides.indentation` | true | Draw guides for leading spaces. |
| `editor.showFoldingControls` | true | Show folding arrows. Collapsed sections can always be reopened. |
| `editor.colorDecorators` | true | Show a swatch at a hexadecimal color under the caret. |
| `editor.cursorBlinking` | true | Animate the editor caret unless reduced motion is enabled. |
| `editor.scrollOnMiddleClick` | true | Start automatic scrolling with the middle mouse button. |
| `scm.diffDecorations` | true | Show changed lines in the editor gutter. |
| `editor.tabFocusMode` | false | Use Tab to move between controls instead of indenting text. |
| `terminal.integrated.cursorBlinking` | true | Animate the cursor in the focused terminal. |
| `terminal.integrated.enableFileLinks` | true | Detect clickable links in terminal output. |
| `explorer.outlineExpanded` | false | Expand the outline for the active document. |
| `explorer.timelineExpanded` | false | Expand the history of the active file. |
| `search.matchCase` | false | Match upper and lower case in workspace searches. |
| `search.wholeWord` | false | Match whole words in workspace searches. |
| `search.useRegex` | false | Interpret the search query as a regular expression. |
| `search.preserveCase` | false | Preserve letter case during workspace replacements. |
| `search.onlyOpenEditors` | false | Limit workspace searches to open documents. |
| `search.useExcludes` | true | Respect ignore and exclusion rules during search. |
| `search.listView` | false | Show a flat list instead of grouping matches by file. |
| `diffEditor.renderSideBySide` | true | Compare changes in two columns. |
| `diffEditor.hideUnchangedRegions.enabled` | false | Fold long unchanged sections of a diff. |
| `diffEditor.ignoreWhitespace` | false | Ignore whitespace in working tree and staged Git comparisons. |
| `problems.showErrors` | true | Include errors in the Problems panel. |
| `problems.showWarnings` | true | Include warnings in the Problems panel. |
| `problems.tableView` | false | Display diagnostics as a table. |
| `editor.reindentOnPaste` | false | Align multiline pasted text with the current indentation. |
| `timeline.showLocalHistory` | true | Include saved local versions in the timeline. |
| `timeline.showGitHistory` | true | Include commits for the current file in the timeline. |
| `git.graph.showCommitHash` | true | Show abbreviated hashes in the source control graph. |

## Comparison scope

The comparison covers [VS Code editing](https://code.visualstudio.com/docs/editing/codebasics), [workbench layout](https://code.visualstudio.com/docs/configure/custom-layout), [IntelliJ IDEA Smart Keys](https://www.jetbrains.com/help/idea/settings-smart-keys.html) and [sticky lines](https://www.jetbrains.com/help/idea/sticky-lines.html).

| Area | KStudio behavior | Remaining differences |
| --- | --- | --- |
| Editing | Independent pairing, deletion, overtype, indentation, multiline paste reindentation, snippets and suggestion policies | Language-specific pairing rules and full code style schemes |
| Navigation and display | Layout, panel alignment, zoom, keymaps, guides, folding, gutter marks, sticky scope (1–3 lines) and per-language editor overrides | Independently movable workbench containers |
| Code intelligence | Inline suggestions, trigger characters, inlay hints, signature help, semantic colors and LSP inspection profiles by diagnostic code | Results depend on installed language services. IDEA plugin-specific settings require their corresponding engines |
| Search and source control | Persisted query flags, list view, diff display, local/Git timeline filters and commit hashes. Whitespace filtering applies to working and staged diffs | Provider-specific preferences |
| Terminal | Shell, text size, blinking, link recognition and named interactive shell profiles with custom environment variables (isolated from build tasks) | Platform-specific shell argument templates |
| Settings scope | User profile, workspace overrides and shared-folder portable snapshot import/export (`KSTUDIO_SETTINGS_SYNC_DIR`) | Cloud sync, organization policies and arbitrary extension settings schemas |
