use serde_json::json;

use super::*;
use std::path::Path;
use std::sync::{Arc, Mutex};

use config::registry::Registry;
use config::service::Settings;
use exthost::scan::scan_extension;
use gpui::{TestAppContext, VisualTestContext};

use crate::host_sync::HostSync;
use crate::languages::Languages;
use crate::theme::load_theme;

fn settings_editor_window(cx: &mut TestAppContext) -> (gpui::Entity<Workbench>, &mut VisualTestContext) {
    let app_root = Path::new(env!("VSCODE_SRC")).to_path_buf();
    let themes = scan_extension(&app_root.join("extensions/theme-defaults"), true).unwrap();
    let theme = load_theme(&[themes], "Dark Modern").unwrap();
    let dir = std::env::temp_dir().join(format!("code-gpui-settings-editor-{}-{}", std::process::id(), crate::test_name()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(dir.join("User")).unwrap();
    let settings = Arc::new(Mutex::new(Settings::load(Registry::with_extensions(&[]), dir.join("User"), None)));
    let (workbench, cx) = cx.add_window_view(|_, cx| {
        let mut workbench = Workbench::new(theme, app_root.clone(), None, Languages::new(&[]), settings, HostSync::new(std::sync::mpsc::channel().0), cx);
        workbench.load_keybindings(crate::keybindings::default_keybindings(&[]), dir.join("User/keybindings.json"));
        workbench
    });
    workbench.update_in(cx, |workbench, window, cx| drop(workbench.execute_command("workbench.action.openSettings2", Vec::new(), window, cx)));
    cx.run_until_parked();
    (workbench, cx)
}

/// Chromium's rows in Commonly Used on 18.2px lines: the 42px group title, Editor: Font Size (number input) 105.61px,
/// Editor: Format On Save (checkbox, two description lines at this width) 97.82px, Files: Auto Save (select) 106.61px.
#[gpui::test]
fn the_rows_take_chromiums_heights(cx: &mut TestAppContext) {
    let (_workbench, cx) = settings_editor_window(cx);
    let heights = ["settings-group-0", "setting-item-1", "setting-item-2", "setting-item-3"].map(|name| cx.debug_bounds(name).unwrap().size.height);
    let chromium = [42., 105.61, 97.82, 106.61];
    assert!(heights.iter().zip(chromium).all(|(height, chromium)| (f32::from(*height) - chromium).abs() < 0.5), "{heights:?}");
}

/// listView.ts measures a dynamic row with `offsetHeight`: the next row starts a whole pixel count below.
#[gpui::test]
fn rows_advance_by_their_rounded_heights(cx: &mut TestAppContext) {
    let (_workbench, cx) = settings_editor_window(cx);
    let [first, second] = ["setting-item-1", "setting-item-2"].map(|name| cx.debug_bounds(name).unwrap());
    assert_eq!(second.origin.y - first.origin.y, first.size.height.round());
}

/// settingsEditor2.css: the checkbox sits in `.setting-item-description` (margin-top -1px), at the description's top,
/// 23.41px below the title's in Chromium.
#[gpui::test]
fn the_checkbox_starts_with_its_description(cx: &mut TestAppContext) {
    let (_workbench, cx) = settings_editor_window(cx);
    let [title, checkbox, description] = ["setting-title-editor.formatOnSave", "setting-checkbox-editor.formatOnSave", "setting-description-editor.formatOnSave"]
        .map(|name| cx.debug_bounds(name).unwrap().origin.y);
    assert_eq!((checkbox - title, description - title), (gpui::px(23.5), gpui::px(23.5)));
}

/// inputBox.css: Editor: Font Size's input is 25px tall, its text 7px in (a 1px border, 6px of padding).
#[gpui::test]
fn the_number_input_takes_input_box_css(cx: &mut TestAppContext) {
    let (_workbench, cx) = settings_editor_window(cx);
    let input = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    let text = cx.debug_bounds("setting-text-value-editor.fontSize").unwrap();
    assert_eq!((input.size.height, text.origin.x - input.origin.x), (gpui::px(25.), gpui::px(7.)));
}

/// The search box is a code editor with simpleEditorOptions.ts's `cursorBlinking`: "solid" keeps its caret through the
/// off half of the blink, where a native input's caret hides.
#[gpui::test]
fn a_solid_cursor_blinking_keeps_the_search_caret(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let carets = workbench.update(cx, |workbench, _| {
        workbench.update_user_setting("editor.cursorBlinking", json!("solid"));
        let off_phase = std::time::Duration::from_millis(600);
        (workbench.input_caret_on(InputId::SettingsSearch, off_phase), workbench.input_caret_on(InputId::Find, off_phase))
    });
    assert_eq!(carets, (true, false));
}

/// suggestEnabledInput.ts `getSuggestEnabledInputOptions`: the search box's editor draws its text at 13px.
#[gpui::test]
fn the_search_text_is_13px(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    cx.simulate_input("font");
    cx.run_until_parked();
    let font_size = workbench.read_with(cx, |workbench, _| workbench.input_font_size(InputId::SettingsSearch));
    assert_eq!(font_size, Some(gpui::px(13.)));
}

#[gpui::test]
fn typed_at_opens_the_search_suggestions_and_enter_inserts_the_selected_one(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let search = |workbench: &gpui::Entity<Workbench>, cx: &mut VisualTestContext| workbench.read_with(cx, |workbench, _| workbench.settings_editor.search.value.clone());
    let suggest_open = |workbench: &gpui::Entity<Workbench>, cx: &mut VisualTestContext| workbench.read_with(cx, |workbench, _| workbench.settings_editor.suggest.is_some());
    cx.simulate_input("font ");
    assert!(!suggest_open(&workbench, cx));
    cx.simulate_input("@");
    assert_eq!(search(&workbench, cx), "font @");
    assert!(suggest_open(&workbench, cx));
    cx.simulate_keystrokes("down enter");
    assert_eq!(search(&workbench, cx), "font @feature:chat ");
    assert!(!suggest_open(&workbench, cx), "accepting does not reopen the widget");

    for char in ["@", "x", "y", "z"] {
        cx.simulate_input(char);
    }
    assert!(!suggest_open(&workbench, cx), "no suggestion matches the word");
    cx.simulate_keystrokes("backspace backspace backspace");
    assert!(!suggest_open(&workbench, cx), "deleting back to the trigger does not reopen it");
    cx.simulate_input(":");
    assert!(suggest_open(&workbench, cx));
    cx.simulate_keystrokes("escape");
    assert!(!suggest_open(&workbench, cx));
    assert_eq!(search(&workbench, cx), "font @feature:chat @:", "escape closes the widget before it clears the search");
}

/// settingsWidgets.ts rows use `setupDelayedHover`: Cmd+K Cmd+I on the focused row shows its hover focused, without
/// trapFocus, so Tab hides it and Escape leaves the focus nowhere. The command runs directly: modalEditorPart.ts
/// keeps its key from a modal editor unless `workbench.editor.useModal` is `all`.
#[gpui::test]
fn show_hover_on_a_focused_list_row_shows_its_delayed_hover(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    cx.simulate_input("files.exclude");
    cx.executor().advance_clock(SEARCH_DELAY);
    cx.run_until_parked();
    workbench.update_in(cx, |workbench, window, cx| {
        let index = workbench.settings_editor.model.settings.iter().position(|setting| setting.key == "files.exclude").expect("the setting");
        workbench.focus_list_widget(index, window, cx);
    });
    cx.run_until_parked();
    let state = |cx: &mut VisualTestContext| workbench.update_in(cx, |workbench, window, _| (workbench.hovers.shown_text().map(str::to_owned), workbench.workbench_hover_focus.is_focused(window)));
    let show_hover = |cx: &mut VisualTestContext| workbench.update_in(cx, |workbench, window, cx| drop(workbench.execute_command("workbench.action.showHover", Vec::new(), window, cx)));
    show_hover(cx);
    assert_eq!(state(cx), (Some("Exclude files matching `**/.git`".to_owned()), true));
    cx.simulate_keystrokes("tab");
    assert_eq!(state(cx), (None, false), "no trapFocus: Tab hides the hover");
    workbench.update_in(cx, |workbench, window, cx| window.focus(&workbench.settings_editor.list.focus.clone(), cx));
    show_hover(cx);
    cx.simulate_keystrokes("escape");
    assert_eq!(state(cx), (None, false));
    assert!(workbench.update_in(cx, |_, window, cx| window.focused(cx).is_none()), "no lastFocusedElementBeforeOpen without trapFocus");
}

/// settingsTree.ts `selectBox.setEnabled(!hasPolicyValue)`: Focus Setting Control and Space leave a policy setting's
/// select closed; the policy indicator's hover action "View policy settings" puts `@hasPolicy` before the query.
#[gpui::test]
fn a_policy_setting_disables_its_select_and_its_hover_applies_the_policy_filter(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    workbench.update(cx, |workbench, cx| {
        let before = workbench.model_creation_options();
        let change = workbench.settings.lock().unwrap().set_policy_values([("UpdateMode".to_string(), json!("none"))].into());
        workbench.configuration_changed(&change, before, cx);
    });
    cx.simulate_input("update.mode");
    cx.executor().advance_clock(SEARCH_DELAY);
    cx.run_until_parked();
    workbench.update_in(cx, |workbench, window, cx| {
        let editor = &workbench.settings_editor;
        let index = editor.model.settings.iter().position(|setting| setting.key == "update.mode").expect("the setting");
        let row = editor.rows.iter().position(|row| matches!(row, Row::Setting(setting, _) if *setting == index));
        workbench.focus_settings_tree(row, window, cx);
        workbench.focus_setting_control(window, cx);
        let space = gpui::KeyDownEvent { keystroke: gpui::Keystroke::parse("space").unwrap(), is_held: false, prefer_character_input: false };
        workbench.setting_control_key(&space, window, cx);
    });
    assert_eq!(workbench.read_with(cx, |workbench, _| workbench.settings_editor.dropdown), None, "a disabled select stays closed");
    let indicator = cx.debug_bounds("setting-policy-update.mode").expect("the policy indicator");
    cx.simulate_mouse_move(indicator.center(), None, gpui::Modifiers::none());
    cx.executor().advance_clock(Duration::from_millis(1500));
    cx.run_until_parked();
    let shown = workbench.read_with(cx, |workbench, _| workbench.hovers.shown_text().map(str::to_owned));
    assert_eq!(shown.as_deref(), Some("This setting is managed by your organization and its actual value cannot be changed."));
    let action = cx.debug_bounds("hover-policy-action").expect("the hover's action");
    cx.simulate_mouse_move(action.center(), None, gpui::Modifiers::none());
    cx.simulate_click(action.center(), gpui::Modifiers::none());
    cx.executor().advance_clock(SEARCH_DELAY);
    cx.run_until_parked();
    assert_eq!(workbench.read_with(cx, |workbench, _| workbench.settings_editor.search.value.clone()), "@hasPolicy update.mode");
}

#[test]
fn filter_toggles_add_and_remove_their_word() {
    assert_eq!(apply_filter_action("", "modifiedSettingsSearch"), "@modified");
    assert_eq!(apply_filter_action("editor", "modifiedSettingsSearch"), "editor @modified");
    assert_eq!(apply_filter_action("editor @modified", "modifiedSettingsSearch"), "editor");
    assert_eq!(apply_filter_action("editor ", "extSettingsSearch"), "editor @ext:");
}

#[test]
fn stable_preview_and_experimental_exclude_each_other() {
    assert_eq!(apply_filter_action("font @tag:preview", "stableSettingsSearch"), "font @stable");
    assert_eq!(apply_filter_action("@stable", "experimentalSettingsSearch"), "@tag:experimental");
}

#[test]
fn filter_menu_checks_the_toggles_in_the_query() {
    let checked: Vec<String> = filter_menu_actions("@modified @tag:advanced")
        .into_iter()
        .filter_map(|action| match action {
            MenuAction::Command { id, checked: true, .. } => Some(id),
            _ => None,
        })
        .collect();
    assert_eq!(checked, ["modifiedSettingsSearch", "advancedSettingsSearch"]);
}

#[test]
fn typed_values_are_validated_by_the_schema_before_they_parse() {
    let integer = json!({ "type": "integer", "minimum": 1 });
    assert_eq!(parse_typed_value(&integer, ValueType::Integer, " 12 "), Ok(json!(12)));
    assert_eq!(parse_typed_value(&integer, ValueType::Integer, "1.5"), Err("Value must be an integer.".to_string()));
    assert_eq!(parse_typed_value(&integer, ValueType::Integer, "0"), Err("Value must be greater than or equal to 1.".to_string()));
    assert_eq!(parse_typed_value(&json!({ "type": "number" }), ValueType::Number, "1.5"), Ok(json!(1.5)));
    assert_eq!(parse_typed_value(&json!({ "type": ["number", "null"] }), ValueType::NullableNumber, ""), Ok(json!(null)));
    assert_eq!(parse_typed_value(&json!({ "type": "string" }), ValueType::String, " a "), Ok(json!(" a ")));
    assert_eq!(parse_typed_value(&json!({ "type": "string", "maxLength": 1 }), ValueType::String, "ab"), Err("Value must be 1 or fewer characters long.".to_string()));
}

#[test]
fn setting_as_json_indents_by_two_spaces() {
    assert_eq!(setting_as_json("editor.fontSize", &json!(14)), "\"editor.fontSize\": 14");
    assert_eq!(setting_as_json("files.exclude", &json!({ "**/.git": true })), "\"files.exclude\": {\n  \"**/.git\": true\n}");
}

#[gpui::test]
fn dragging_the_toc_sash_resizes_the_toc_and_stores_its_width(cx: &mut TestAppContext) {
    use gpui::{Modifiers, MouseButton, MouseDownEvent, MouseUpEvent, point, px};
    let (workbench, cx) = settings_editor_window(cx);
    let stored = |workbench: &gpui::Entity<Workbench>, cx: &mut VisualTestContext| {
        workbench.read_with(cx, |workbench, _| workbench.profile_storage.lock().unwrap().get(SPLIT_VIEW_WIDTH_KEY).map(|raw| raw.to_string()))
    };
    let toc_width = |workbench: &gpui::Entity<Workbench>, cx: &mut VisualTestContext| workbench.read_with(cx, |workbench, _| workbench.settings_editor.split.as_ref().unwrap().sizes()[0]);
    assert_eq!(toc_width(&workbench, cx), TOC_RESET_WIDTH);
    assert_eq!(stored(&workbench, cx), None);

    let sash = cx.debug_bounds("settings-sash").unwrap().center();
    cx.simulate_mouse_down(sash, MouseButton::Left, Modifiers::none());
    cx.simulate_mouse_move(sash + point(px(60.), px(0.)), MouseButton::Left, Modifiers::none());
    cx.simulate_mouse_up(sash + point(px(60.), px(0.)), MouseButton::Left, Modifiers::none());
    assert_eq!(toc_width(&workbench, cx), TOC_RESET_WIDTH + 60.);
    assert_eq!(stored(&workbench, cx).as_deref(), Some("260"));

    let sash = cx.debug_bounds("settings-sash").unwrap().center();
    cx.simulate_event(MouseDownEvent { button: MouseButton::Left, position: sash, modifiers: Modifiers::none(), click_count: 2, first_mouse: false });
    cx.simulate_event(MouseUpEvent { button: MouseButton::Left, position: sash, modifiers: Modifiers::none(), click_count: 2 });
    assert_eq!(toc_width(&workbench, cx), TOC_RESET_WIDTH, "a double click resets the TOC width");
    assert_eq!(stored(&workbench, cx).as_deref(), Some("200"));

    workbench.update_in(cx, |workbench, window, cx| {
        workbench.profile_storage.lock().unwrap().set(SPLIT_VIEW_WIDTH_KEY, "150".to_string());
        drop(workbench.execute_command("workbench.action.closeModalEditor", Vec::new(), window, cx));
    });
    cx.run_until_parked();
    workbench.update_in(cx, |workbench, window, cx| {
        drop(workbench.execute_command("workbench.action.openSettings2", Vec::new(), window, cx));
    });
    cx.run_until_parked();
    assert_eq!(toc_width(&workbench, cx), 150., "reopening starts at the stored width");
}

#[gpui::test]
fn clicking_a_settings_input_edits_that_row_and_saves_before_switching(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    cx.simulate_input("@id:editor.fontSize,editor.fontFamily");
    cx.executor().advance_clock(SEARCH_DELAY);
    cx.run_until_parked();
    let number = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    cx.simulate_click(number.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    assert!(workbench.update_in(cx, |workbench, window, _| workbench.settings_editor.value_focus.is_focused(window)), "a click should focus the number field");
    cx.simulate_input("19");
    cx.run_until_parked();
    let family = cx.debug_bounds("setting-text-editor.fontFamily").unwrap();
    cx.simulate_click(family.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    assert_eq!(workbench.read_with(cx, |workbench, _| workbench.setting("editor.fontSize").as_f64()), Some(19.));
    cx.simulate_input("Test Mono");
    cx.run_until_parked();
    cx.simulate_click(family.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    cx.simulate_input("字体");
    cx.run_until_parked();
    cx.executor().advance_clock(SLOW_UPDATE_DELAY);
    cx.run_until_parked();
    let saved = workbench.read_with(cx, |workbench, _| workbench.setting("editor.fontFamily"));
    let saved = saved.as_str().unwrap();
    assert!(saved.contains("字体") && saved.replace("字体", "") == "Test Mono", "{saved}");
}

#[gpui::test]
fn settings_mouse_controls_commit_checkbox_and_dropdown(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let checkbox = cx.debug_bounds("setting-checkbox-editor.formatOnSave").unwrap();
    cx.simulate_click(checkbox.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    assert_eq!(workbench.read_with(cx, |workbench, _| workbench.setting("editor.formatOnSave")), json!(true));
    let select = cx.debug_bounds("setting-select-files.autoSave").unwrap();
    cx.simulate_click(select.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    let option = cx.debug_bounds("setting-option-1").unwrap();
    cx.simulate_click(option.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    assert_eq!(workbench.read_with(cx, |workbench, _| workbench.setting("files.autoSave")), json!("afterDelay"));
}

#[gpui::test]
fn save_settings_flushes_decimal_zoom_without_writing_the_virtual_editor(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    cx.simulate_input("zoom");
    cx.executor().advance_clock(SEARCH_DELAY);
    cx.run_until_parked();
    let user = workbench.read_with(cx, |workbench, _| workbench.settings.lock().unwrap().user_home().to_owned());
    let field = cx.debug_bounds("setting-text-window.zoomLevel").expect("zoom level field");
    cx.simulate_click(field.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    let (scale, viewport) = workbench.update_in(cx, |_, window, _| (window.scale_factor(), window.viewport_size()));
    for (command, value) in [("workbench.action.files.save", "1.2"), ("saveAll", "0.7"), ("workbench.action.files.saveWithoutFormatting", "-0.5"), ("saveAll", "0")] {
        workbench.update_in(cx, |workbench, window, cx| workbench.edit_settings_value(|input| input.select_all(), window, cx));
        cx.simulate_input(value);
        cx.run_until_parked();
        workbench.update_in(cx, |workbench, window, cx| drop(workbench.execute_command(command, Vec::new(), window, cx)));
        cx.run_until_parked();
        let messages = workbench.read_with(cx, |workbench, _| workbench.notifications.model.items.iter().map(|item| item.message.text()).collect::<Vec<_>>());
        assert!(!messages.iter().any(|text| text.contains("settingseditor") || text.contains("ENOPRO")), "{command}: {messages:?}");
        let expected = 1.2_f64.powf(value.parse().unwrap()) as f32;
        workbench.update_in(cx, |_, window, cx| {
            assert_eq!(window.ui_zoom(), expected);
            assert_eq!(window.scale_factor(), scale * expected);
            assert_eq!(window.viewport_size(), viewport.map(|v| v / expected));
            window.bounds_changed(cx);
            assert_eq!(window.scale_factor(), scale * expected);
        });
        let reloaded = Settings::load(Registry::with_extensions(&[]), user.clone(), None);
        assert_eq!(reloaded.get_value(Some("window.zoomLevel"), &Default::default()).and_then(|v| v.as_f64()), Some(value.parse::<f64>().unwrap()), "{command}");
    }
}

#[gpui::test]
fn save_shortcut_and_debounce_preserve_the_settings_file(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let path = workbench.read_with(cx, |workbench, _| workbench.settings.lock().unwrap().user_files().settings.clone());
    let field = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    cx.simulate_click(field.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    let enter = |cx: &mut VisualTestContext, text: &str| {
        cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-a"));
        cx.simulate_input(text);
        cx.run_until_parked();
    };
    let read = || {
        let settings = Settings::load(Registry::with_extensions(&[]), path.parent().unwrap().to_owned(), None);
        settings.get_value(Some("editor.fontSize"), &Default::default()).and_then(|v| v.as_f64())
    };
    enter(cx, "21");
    cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-s"));
    cx.run_until_parked();
    assert_eq!(read(), Some(21.));
    enter(cx, "23");
    cx.executor().advance_clock(SLOW_UPDATE_DELAY);
    cx.run_until_parked();
    assert_eq!(read(), Some(23.));

    let broken = "{ invalid, ";
    std::fs::write(&path, broken).unwrap();
    enter(cx, "26");
    cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-s"));
    cx.run_until_parked();
    assert_eq!(std::fs::read_to_string(&path).unwrap(), broken);
    let messages = workbench.read_with(cx, |workbench, _| workbench.notifications.model.items.iter().map(|item| item.message.text()).collect::<Vec<_>>());
    assert!(messages.iter().any(|text| text.contains("editor.fontSize") && !text.contains("ENOPRO")), "{messages:?}");

    // Repair the JSON externally. The visible value should be retryable
    // without editing again, and the other setting must survive.
    let repaired = r#"{ "editor.fontSize": 23, "editor.lineHeight": 34 }"#;
    std::fs::write(&path, repaired).unwrap();
    workbench.update(cx, |wb, cx| wb.reload_changed_settings_files(cx));
    cx.executor().advance_clock(SLOW_UPDATE_DELAY);
    cx.run_until_parked();
    assert_eq!(std::fs::read_to_string(&path).unwrap(), repaired);
    cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-s"));
    cx.run_until_parked();
    assert_eq!(read(), Some(26.));
    let actual: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
    assert_eq!(actual["editor.lineHeight"], 34);
    std::fs::write(&path, repaired).unwrap();
    cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-s"));
    cx.run_until_parked();
    assert_eq!(std::fs::read_to_string(&path).unwrap(), repaired, "completed retry must not write again");
}

#[gpui::test]
fn settings_tree_navigation_flushes_the_input_before_discarding_it(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let field = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    cx.simulate_click(field.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    cx.simulate_input("29");
    workbench.update_in(cx, |wb, window, cx| wb.focus_settings_tree(None, window, cx));
    cx.executor().advance_clock(SLOW_UPDATE_DELAY);
    cx.run_until_parked();
    assert_eq!(workbench.read_with(cx, |wb, _| wb.setting("editor.fontSize").as_f64()), Some(29.));
}

#[gpui::test]
fn failed_debounce_can_retry_with_save_all_but_not_after_changing_scope(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let path = workbench.read_with(cx, |wb, _| wb.settings.lock().unwrap().user_files().settings.clone());
    let field = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    cx.simulate_click(field.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    for (draft, change_scope) in [("27", false), ("28", true)] {
        std::fs::write(&path, "{ invalid").unwrap();
        cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-a"));
        cx.simulate_input(draft);
        cx.executor().advance_clock(SLOW_UPDATE_DELAY);
        cx.run_until_parked();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "{ invalid");
        std::fs::write(&path, "{}").unwrap();
        workbench.update_in(cx, |wb, window, cx| {
            assert!(wb.settings_editor.writing.as_ref().unwrap().timer.is_none());
            if change_scope {
                wb.set_settings_search("@lang:rust".to_string(), window, cx);
            }
            drop(wb.execute_command("workbench.action.files.saveAll", vec![], window, cx));
        });
        cx.run_until_parked();
        let written: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
        if change_scope {
            assert_eq!(written, json!({}));
        } else {
            assert_eq!(written["editor.fontSize"].as_f64(), Some(27.));
        }
    }
}

#[gpui::test]
fn scheduled_settings_writes_cannot_follow_a_reused_row_or_new_policy(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    let path = workbench.read_with(cx, |wb, _| wb.settings.lock().unwrap().user_files().settings.clone());
    let field = cx.debug_bounds("setting-text-editor.fontSize").unwrap();
    cx.simulate_click(field.center(), gpui::Modifiers::none());
    cx.run_until_parked();
    let initial = std::fs::read(&path).ok();
    for case in ["key", "folder", "language", "target", "policy"] {
        cx.simulate_keystrokes(&crate::keybindings::primary_keys("secondary-a"));
        cx.simulate_input("31");
        workbench.update(cx, |wb, cx| {
            let editor = &mut wb.settings_editor;
            let index = editor.value.as_ref().unwrap().0;
            let write = editor.writing.as_mut().unwrap();
            match case {
                "key" => write.key = "editor.lineHeight".into(),
                "folder" => write.folder = Some(path.clone()),
                "language" => write.language = Some("rust".into()),
                "target" => write.target = Target::Workspace,
                "policy" => editor.inspections[index].has_policy_value = true,
                _ => unreachable!(),
            }
            assert!(!wb.save_settings_input(cx), "{case}");
        });
        cx.executor().advance_clock(SLOW_UPDATE_DELAY);
        cx.run_until_parked();
        assert_eq!(std::fs::read(&path).ok(), initial, "{case}");
    }
}

#[gpui::test]
fn zoom_commands_respect_the_per_window_preference(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    for local in [true, false] {
        workbench.update_in(cx, |workbench, _, cx| {
            workbench.update_setting("window.zoomPerWindow", serde_json::json!(local));
            workbench.update_setting("window.zoomLevel", serde_json::json!(1.2));
            workbench.apply_window_zoom(cx);
        });
        cx.run_until_parked();
        for (command, expected) in [("zoomIn", 2.), ("zoomOut", 1.), ("zoomReset", if local { 1.2 } else { 0. })] {
            workbench.update_in(cx, |workbench, window, cx| drop(workbench.execute_command(&format!("workbench.action.{command}"), Vec::new(), window, cx)));
            cx.run_until_parked();
            workbench.update_in(cx, |workbench, window, _| {
                assert_eq!(window.ui_zoom(), 1.2_f64.powf(expected) as f32, "{command}");
                assert_eq!(workbench.window_zoom_factor(), 1.2_f64.powf(if local { 1.2 } else { expected }) as f32);
            });
        }
    }
}

#[gpui::test]
fn platform_click_hits_bottom_manage_button_at_zoom_level_two(cx: &mut TestAppContext) {
    let (workbench, cx) = settings_editor_window(cx);
    workbench.update_in(cx, |workbench, _, cx| {
        workbench.update_setting("window.zoomLevel", serde_json::json!(2.0));
        workbench.apply_window_zoom(cx);
    });
    cx.run_until_parked();

    let zoom = workbench.update_in(cx, |_, window, _| window.ui_zoom());
    assert!((zoom - 1.44).abs() < 0.001, "expected 1.44 zoom, got {zoom}");

    let manage = workbench.read_with(cx, |workbench, cx| workbench.drawn_action_bar_item_bounds("global-activity", "manage", cx));
    let platform_center = manage.center().map(|v| v * zoom);

    let click_platform = |cx: &mut VisualTestContext, position| {
        cx.simulate_platform_input(gpui::PlatformInput::MouseMove(gpui::MouseMoveEvent {
            position,
            pressed_button: None,
            modifiers: gpui::Modifiers::default(),
        }));
        cx.simulate_platform_input(gpui::PlatformInput::MouseDown(gpui::MouseDownEvent {
            button: gpui::MouseButton::Left,
            position,
            modifiers: gpui::Modifiers::default(),
            click_count: 1,
            first_mouse: false,
        }));
        cx.simulate_platform_input(gpui::PlatformInput::MouseUp(gpui::MouseUpEvent {
            button: gpui::MouseButton::Left,
            position,
            modifiers: gpui::Modifiers::default(),
            click_count: 1,
        }));
    };

    // Unzoomed layout position must NOT open the Manage menu when zoomed 1.44x.
    click_platform(cx, manage.center());
    assert!(workbench.read_with(cx, |workbench, _| workbench.context_menu.is_none()), "unzoomed click should not open Manage menu");

    // Drawn platform position (y > layout viewport height) MUST hit the Settings gear button and open its Manage menu.
    click_platform(cx, platform_center);
    assert!(workbench.read_with(cx, |workbench, _| workbench.context_menu.is_some()), "platform click at 1.44x drawn position must open Manage menu");
}
