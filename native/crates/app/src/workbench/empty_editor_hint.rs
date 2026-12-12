//! emptyTextEditorHint.ts without its inline chat parts: an empty plain text untitled editor shows "Select a
//! language (⌘K M) to get started. Start typing to dismiss or don't show this again." at its first line.

use gpui::{AnyElement, Context, InteractiveText, StyledText, div, prelude::*, px};
use serde_json::json;

use super::Workbench;
use crate::editor::OpenEditor;
use crate::keybindings;

mod actions;

pub(super) use actions::EmptyEditorHint;

const SETTING: &str = "workbench.editor.empty.hint";
const CHANGE_LANGUAGE: &str = "workbench.action.editor.changeLanguageMode";

/// The language pack marks both links. Compute byte ranges after translating and
/// keep shortcut text outside the markup parser.
fn hint_links(template: &str, shortcut: Option<&str>) -> Option<(String, std::ops::Range<usize>, std::ops::Range<usize>)> {
    let (prefix, language, rest) = crate::nls::marked_link(template)?;
    let (between, dismiss, suffix) = crate::nls::marked_link(rest)?;
    let between = match shortcut {
        Some(label) => between.replace("{0}", label),
        None => between.replace(" ({0})", "").replace("({0})", "").replace("{0}", ""),
    };
    let start = prefix.len();
    let second = start + language.len() + between.len();
    Some((format!("{prefix}{language}{between}{dismiss}{suffix}"), start..start + language.len(), second..second + dismiss.len()))
}

impl Workbench {
    /// `shouldRenderHint` for the default hint: not `hidden`, a writable empty untitled model in plain text, no
    /// injected text on its first line.
    fn shows_empty_editor_hint(&self, editor: &OpenEditor) -> bool {
        let document = editor.document();
        self.setting(SETTING) != json!("hidden")
            && document.scheme == "untitled"
            && document.language_id == crate::languages::PLAINTEXT
            && document.lines.iter().all(String::is_empty)
            && document.lines.len() == 1
            && !editor.injected_text.iter().any(|text| text.position.line == 0)
            && self.active_editor_readonly().is_none()
            && !self.empty_editor_hint.closed_for_models.contains(&editor.model_id)
    }

    /// The list of actions when it fits an editor `editor_width` wide, else `EmptyTextEditorHintContentWidget` at
    /// line 1, column 1: italic, 4px from the text, in `input.placeholderForeground` with `textLink.foreground` links.
    pub(super) fn empty_editor_hint(&self, editor: &OpenEditor, content_left: f32, editor_width: f32, window: &gpui::Window, cx: &mut Context<Self>) -> Option<AnyElement> {
        self.empty_editor_hint.hide_actions_of(editor.model_id);
        if !self.shows_empty_editor_hint(editor) {
            return None;
        }
        if let Some((width, top)) = self.empty_editor_hint_actions_layout(editor, editor_width) {
            return Some(self.empty_editor_hint_actions(editor, editor_width, width, top, window, cx));
        }
        let context = std::collections::HashMap::new();
        let label = self.keybindings.resolver.lookup_primary_keybinding(CHANGE_LANGUAGE, &context).map(|item| keybindings::label(&item.keybinding));
        let link = gpui::HighlightStyle { color: Some(self.color("textLink.foreground").into()), ..Default::default() };
        let template = crate::nls::localize_key(
            Some("vs/workbench/contrib/codeEditor/browser/emptyTextEditorHint/emptyTextEditorHintController#emptyTextEditorHintWithoutInlineChat"),
            "[[Select a language]] ({0}) to get started. Start typing to dismiss or [[don't show]] this again.",
        );
        let (text, language, dont_show) = hint_links(&template, label.as_deref())?;
        let top = editor.line_top(0, self.editors.viewport) - editor.scroll.top;
        let weak = cx.entity().downgrade();
        let styled = StyledText::new(text).with_highlights([(language.clone(), link), (dont_show.clone(), link)]);
        let links = InteractiveText::new("empty-editor-hint", styled).on_click(vec![language, dont_show], move |index, window, cx| {
            let _ = weak.update(cx, |workbench, cx| {
                window.focus(&workbench.editor_focus, cx);
                match index {
                    0 => drop(workbench.execute_command(CHANGE_LANGUAGE, Vec::new(), window, cx)),
                    _ => workbench.update_setting(SETTING, json!("hidden")),
                }
                cx.notify();
            });
        });
        // `width: max-content` inside the content widgets layer: the text wraps at the editor's content width.
        let hint = div()
            .absolute()
            .left(px(content_left - editor.scroll.left + 4.))
            .top(px(top))
            .max_w(px(self.editors.viewport.width - 4.))
            .italic()
            .text_color(self.color("input.placeholderForeground"))
            .child(links);
        Some(hint.into_any_element())
    }
}

#[cfg(test)]
mod tests {
    use gpui::TestAppContext;
    use serde_json::json;

    use crate::workbench::goto_symbol::tests::{open, run};

    #[test]
    fn translated_hint_links_follow_the_markers_even_after_multibyte_shortcuts() {
        let input = "先[[选择语言]] ({0})，或[[不再显示]]。";
        for shortcut in [None, Some("⌘K M"), Some("[[按键]]")] {
            let (text, language, hide) = super::hint_links(input, shortcut).unwrap();
            assert_eq!(&text[language], "选择语言");
            assert_eq!(&text[hide], "不再显示");
            assert!(!text.contains("{0}"));
            assert_eq!(text.contains('('), shortcut.is_some());
        }
    }

    #[gpui::test]
    fn the_hint_shows_in_an_empty_plain_text_untitled_editor_only(cx: &mut TestAppContext) {
        let (workbench, cx, _, _) = open(cx, "empty-hint", "text");
        let shows = |cx: &mut gpui::VisualTestContext| workbench.read_with(cx, |workbench, _| workbench.shows_empty_editor_hint(workbench.editors.active().unwrap()));
        assert!(!shows(cx), "a file editor");
        run(&workbench, cx, "workbench.action.files.newUntitledFile");
        assert!(shows(cx));
        workbench.update_in(cx, |workbench, window, cx| drop(workbench.execute_command("type", vec![json!({ "text": "a" })], window, cx)));
        assert!(!shows(cx), "typing dismisses it");
        run(&workbench, cx, "deleteLeft");
        assert!(shows(cx));
        workbench.update(cx, |workbench, _| workbench.update_setting(super::SETTING, json!("hidden")));
        assert!(!shows(cx), "don't show");
    }
}
