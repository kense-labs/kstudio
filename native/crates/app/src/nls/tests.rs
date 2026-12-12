use serde_json::json;

use super::*;

#[test]
fn index_maps_english_messages_to_the_pack() {
    let index = "vs/a\tinstalled\tInstalled\nvs/b\tinstalled\tInstalled\nvs/c\tquote\tSay \\\"hi\\\"\\n\n";
    let contents = json!({ "vs/b": { "installed": "Installé" }, "vs/c": { "quote": "Dis « salut »" } });
    let translations = translations_from(index, &contents);
    assert!(matches!(translations.get_key_value("Installed"), Some((Cow::Borrowed(_), Cow::Borrowed(_)))));
    assert_eq!(translations["Installed"], "Installé", "vs/a has no translation, vs/b's counts");
    assert_eq!(translations["Say \"hi\"\n"], "Dis « salut »");
}

#[test]
fn a_palette_title_two_modules_translate_resolves_per_module() {
    let reference: Value = serde_json::from_str(include_str!("../command_palette/reference-commands.json")).unwrap();
    let contents = json!({
        "vs/workbench/electron-browser/actions/windowActions": { "zoomIn": "Vergrößern" },
        "vs/workbench/contrib/mediaPreview/browser/mediaPreviewActions": { "imagePreview.zoomIn": "Bild vergrößern" },
    });
    let mut titles: Vec<_> = reference["commandPalette"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|item| item["title"] == "Zoom In")
        .map(|item| (item["id"].as_str().unwrap(), keyed(&contents, item["titleKey"].as_str().expect("a titleKey"), "Zoom In").into_owned()))
        .collect();
    titles.sort();
    assert_eq!(titles, [("imagePreview.zoomIn", "Bild vergrößern".to_owned()), ("workbench.action.browser.zoomIn", "Zoom In".to_owned()), ("workbench.action.zoomIn", "Vergrößern".to_owned())]);
}

#[test]
fn menu_bar_items_and_view_titles_resolve_per_scope() {
    let contents = json!({
        "vs/workbench/browser/parts/titlebar/menubar.contribution": { "mTerminal": "&&Terminal-Menü" },
        "vs/workbench/contrib/terminal/browser/terminal.contribution": { "miToggleIntegratedTerminal": "&&Terminal-Ansicht" },
        "vs/workbench/contrib/scm/browser/scm.contribution": { "source control": "Quellcodeverwaltung", "source control view": "Quellcodeverwaltungsansicht" },
    });
    let view_menu = format!("{:?}", crate::menus::MenuId::MenubarViewMenu);
    assert_eq!(scoped(&contents, &view_menu, "&&Terminal"), "&&Terminal-Ansicht", "View > Terminal, not the Terminal menu");
    assert_eq!(scoped(&contents, "workbench.view.scm", "Source Control"), "Quellcodeverwaltung", "the container's title");
    assert_eq!(scoped(&contents, "workbench.scm", "Source Control"), "Quellcodeverwaltungsansicht", "the Changes view's merged title");
    assert_eq!(scoped(&contents, "workbench.explorer.fileView", "Source Control"), "Source Control", "a folder's name stays");
}

#[test]
fn the_build_index_holds_workbench_messages() {
    let lines: Vec<String> = index_entries(INDEX).map(|(module, key, text)| format!("{module}\t{key}\t{text}")).collect();
    assert!(lines.iter().any(|line| line == "vs/workbench/contrib/localization/common/localizationsActions\tchooseLocale\tSelect Display Language"));
    assert!(lines.iter().any(|line| line == "vs/workbench/services/localization/electron-browser/localeService\trestart\t&&Restart"), "an object key with a comment");
    // The keys view_containers.rs names the view commands by.
    for line in ["vs/workbench/services/views/browser/viewsService\tshow view\tShow {0}", "vs/workbench/services/views/browser/viewsService\ttoggle view\tToggle {0}", "vs/workbench/services/views/browser/viewsService\tfocus view\tFocus on {0} View", "vs/platform/action/common/actionCommonCategories\tview\tView"] {
        assert!(lines.iter().any(|indexed| indexed == line), "{line}");
    }
}

#[test]
fn unescapes_typescript_literals() {
    assert_eq!(unescape(r"It\'s \u00e9t\u00e9\t\\"), "It's été\t\\");
}

#[test]
fn chinese_locales() {
    assert_eq!(process_zh_locale("zh-hans-cn"), "zh-cn");
    assert_eq!(process_zh_locale("zh-hant-tw"), "zh-tw");
    assert_eq!(process_zh_locale("fr-fr"), "fr-fr");
}

#[test]
fn argv_locale_is_written_and_cleared() {
    let file = std::env::temp_dir().join(format!("kstudio-argv-locale-{}/argv.json", std::process::id()));
    let _ = std::fs::remove_dir_all(file.parent().unwrap());
    let options = |_: &str| FormattingOptions { tab_size: 4, insert_spaces: false, eol: "\n".into() };
    write_argv_locale(&file, Some("fr"), options).unwrap();
    assert_eq!(user_locale(None, &file), "fr");
    assert_eq!(user_locale(Some("DE"), &file), "de", "--locale wins");
    write_argv_locale(&file, None, options).unwrap();
    assert!(!std::fs::read_to_string(&file).unwrap().contains("locale"));
    std::fs::remove_dir_all(file.parent().unwrap()).unwrap();
}

/// Chromium's locale on Windows is a BCP 47 tag of the UI language (`en-US`, `pl-PL`).
#[cfg(target_os = "windows")]
#[test]
fn the_windows_ui_language_is_the_os_locale() {
    let locale = os_locale();
    assert!(locale.len() >= 2 && locale.chars().all(|char| char.is_ascii_alphanumeric() || char == '-'), "{locale}");
}

#[test]
fn first_window_uses_bundled_translations_without_a_profile() {
    let empty = std::env::temp_dir().join(format!("kstudio-no-profile-{}", std::process::id()));
    for (tag, language) in [
        ("zh_Hans_CN", "zh-cn"), ("zh-HK", "zh-tw"), ("zh-Hant", "zh-tw"), ("zh", "zh-cn"),
        ("ja-JP", "ja"), ("ko-KR", "ko"), ("de-AT", "de"), ("fr-CA", "fr"), ("es-MX", "es"),
        ("it", "it"), ("pt-BR", "pt-br"), ("cs", "cs"), ("pl", "pl"), ("tr", "tr"), ("ru", "ru"),
        ("en-GB", "en"), ("xx", "en"),
    ] {
        let resolved = resolve_display_language(Path::new(env!("VSCODE_SRC")), &empty, &normalize_locale(tag));
        assert_eq!(resolved.language, language, "{tag}");
        if language != "en" {
            for id in ["vscode", "vscode.git"] {
                let file = resolved.translations[id].as_str().unwrap();
                let messages: Value = serde_json::from_slice(&std::fs::read(file).unwrap()).unwrap();
                assert!(!messages["contents"].as_object().unwrap().is_empty());
                if language == "zh-cn" && id == "vscode" {
                    assert_eq!(translations_from(INDEX, &messages["contents"])["Select Display Language"], "选择显示语言");
                }
            }
        }
    }
    assert_eq!(user_locale(None, &empty.join("argv.json")), system_locale());
    assert!(!empty.exists());
}

#[test]
fn manage_menu_resolves_the_bundled_chinese_translations() {
    let pack: Value = serde_json::from_str(include_str!("../../../../../port/extensions/vscode-language-pack-zh-hans/translations/main.i18n.json")).unwrap();
    for (scope, titles) in [
        ("GlobalActivity", &["Command Palette...", "Profiles", "Settings", "Extensions", "Keyboard Shortcuts", "Snippets", "Tasks", "Themes", "Layout Density"][..]),
        ("ThemesSubMenu", &["Color Theme", "File Icon Theme", "Product Icon Theme"][..]),
        ("LayoutDensityMenu", &["Default", "Compact"][..]),
    ] {
        for title in titles {
            assert_ne!(scoped(&pack["contents"], scope, title), *title, "{scope} {title}");
        }
    }
}

#[test]
fn settings_language_preserves_keys_and_links() {
    // The process-wide language is initialized once. Keep English reference tests independent.
    if std::env::var_os("KSTUDIO_SETTINGS_TEST_CHILD").is_none() {
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "nls::tests::settings_language_preserves_keys_and_links"])
            .env("KSTUDIO_SETTINGS_TEST_CHILD", "1")
            .status().unwrap();
        assert!(status.success());
        return;
    }
    let empty = std::env::temp_dir().join(format!("studio-settings-{}", std::process::id()));
    init(&resolve_display_language(Path::new(env!("VSCODE_SRC")), &empty, "zh-cn"));
    let groups = crate::default_settings::registered_groups(&config::registry::Registry::core(), config::service::Target::User);
    let model = crate::settings_editor::Model::new(&groups, false, str::to_owned);
    assert_eq!(model.root.children[0].label, "常用设置");
    for label in ["Settings", "User", "Workspace", "Search settings", "Text Editor", "Window", "Extensions"] {
        assert_ne!(ui(label), label);
    }
    let find = |key: &str| model.settings.iter().find(|s| s.key == key).unwrap();
    assert_eq!(ui("file results"), "文件结果");
    for source in ["recently opened", "No matching results", "Active and Default", "Close Editor"] {
        assert_ne!(ui(source), source);
    }
    let prompt = format_message("Select editor for '{0}'", &["{0}.txt"]);
    assert!(prompt.contains("{0}.txt") && !prompt.contains("Select editor"), "{prompt}");
    let position = format_message("Press 'Enter' to go to line {0} at column {1}.", &["42", "17"]);
    assert!(position.contains("42") && position.contains("17") && !position.contains("Press"), "{position}");
    assert_eq!(command_title("editor.foldLevel4", "Fold Level 4"), "折叠级别 4");
    assert_eq!(command_title("editor.emmet.action.expandAbbreviation", "Emmet: Expand Abbreviation"), "Emmet: 展开缩写");
    let schema = json!({"type":"number", "minimum":-8, "maximum":8});
    assert_eq!(crate::settings_editor::validation::validate(&schema, &json!(12)), "值必须小于或等于 8。");
    assert_eq!(crate::settings_editor::validation::validate(&schema, &json!(1.2)), "");
    let font = find("editor.fontSize");
    assert_eq!(crate::settings_editor::setting_key_to_display_format(&font.key, "", false), ("编辑器".to_string(), "字体大小".to_string()));
    assert_ne!(crate::settings_editor::find_matches("字体大小", font, None).0, 0);
    assert_ne!(crate::settings_editor::find_matches("editor.fontSize", font, None).0, 0);
    let inlay = find("editor.inlayHints.fontSize").description.join("");
    assert!(inlay.contains("`5`") && inlay.contains("内嵌提示的字号") && inlay.contains("`#editor.fontSize#`") && !inlay.contains("{1}"), "{inlay}");
    assert_eq!(setting_label("Editor › Inlay Hints"), "编辑器 › 内嵌提示");
    let save = find("editor.formatOnSave").description.join("\n");
    assert!(save.contains("保存") && save.contains("`#files.autoSave#`") && !save.contains("{0}"), "{save}");
    assert!(find("files.autoSave").description.join("").contains("自动保存"));
    for key in ["window.zoomLevel", "window.zoomPerWindow", "workbench.browser.pageZoom"] {
        let message = find(key).description.join("");
        assert!(message.contains("缩放") && !message.contains("{0}"), "{key}: {message}");
    }
    assert!(find("window.zoomLevel").description.join("").contains("`#window.zoomPerWindow#`"));
    assert_eq!(setting_label("Match Window"), "跟随窗口");
    assert_eq!(crate::keybindings_editor::Source::System.display_label(), "系统");
    assert_eq!(crate::keybindings_editor::Source::User.display_label(), "用户");
    for label in ["Search", "Welcome", "You have no recent folders,", "to start.", "Add Cursor Above", "Install", "Install Pre-Release", "Run and Debug", "Clear Filters"] {
        assert_ne!(ui(label), label);
    }
}

#[test]
fn interpolated_arguments_are_never_reinterpreted() {
    assert_eq!(format_message("{1} / {0} / {1} / {3}", &["$2", "{0}"]), "{0} / $2 / {0} / {3}");
}

#[test]
fn recommendation_notifications_use_each_bundled_pack() {
    use crate::extension_recommendations::{notification_text, prompt_message};
    let empty = std::env::temp_dir().join(format!("studio-recommendations-{}", std::process::id()));
    let supplemental: HashMap<String, HashMap<String, String>> = serde_json::from_str(include_str!("notifications.json")).unwrap();
    let locales: Value = serde_json::from_str(include_str!("settings.json")).unwrap();
    for locale in locales.as_object().unwrap().keys() {
        let nls = resolve_display_language(Path::new(env!("VSCODE_SRC")), &empty, locale);
        let mut pack: Value = serde_json::from_slice(&std::fs::read(nls.translations["vscode"].as_str().unwrap()).unwrap()).unwrap();
        let mut contents = pack["contents"].take();
        customize_notifications(&mut contents, locale);
        let module = "vs/workbench/contrib/extensions/browser/extensionRecommendationNotificationService";
        let mut messages = serde_json::json!({});
        messages[module] = contents[module].take();
        let _guard = test_pack::set(messages);
        let item = |name: &str, publisher: &str| (name.to_owned(), publisher.to_owned());
        let mut items = vec![item("Tool {1}", "ms-vscode")];
        for publisher in ["ms-vscode", "oxc", "another", "other"] {
            let text = prompt_message(&items);
            assert!(!text.contains("Do you want to install") && !text.contains("this repository") && text.contains("ms-vscode"), "{locale}: {text}");
            if items.len() == 1 {
                assert!(text.contains("Tool {1}"), "{locale}: {text}");
            }
            if items.len() == 4 && locale == "zh-cn" {
                assert_eq!(text, "是否安装当前仓库推荐的扩展（来自 ms-vscode、oxc 等发布者）？");
            }
            if locale == "zh-tw" {
                let expected = match items.len() {
                    1 => "是否安裝此存放庫建議的延伸模組「Tool {1}」（由 ms-vscode 發行）？",
                    2 => "是否安裝此存放庫建議的延伸模組（由 ms-vscode 發行）？",
                    3 => "是否安裝此存放庫建議的延伸模組（由 ms-vscode 和 oxc 發行）？",
                    _ => "是否安裝此存放庫建議的延伸模組（由 ms-vscode、oxc 等發行者提供）？",
                };
                assert_eq!(text, expected);
            }
            items.push(item("Other", publisher));
        }
        for (key, source) in [("install", "Install"), ("show recommendations", "Show Recommendations"), ("donotShowAgain", "Don't Show Again for this Repository")] {
            assert_ne!(notification_text(key, source, &[]), source, "{locale} {key}");
        }
        for (source, text) in &supplemental[locale] {
            for slot in ["{0}", "{1}"] {
                assert_eq!(source.matches(slot).count(), text.matches(slot).count(), "{locale} {source}");
            }
        }
    }
}

#[test]
fn notification_templates_resolve_and_preserve_arguments_in_all_display_languages() {
    let supplemental: HashMap<String, HashMap<String, String>> = serde_json::from_str(include_str!("notifications.json")).unwrap();
    let empty = std::env::temp_dir().join(format!("studio-alerts-{}", std::process::id()));
    let slots = regex::Regex::new(r"\{[0-9]+\}").unwrap();
    let arguments = |text: &str| {
        let mut args = slots.find_iter(text).map(|m| m.as_str().to_owned()).collect::<Vec<_>>();
        args.sort();
        args
    };
    let mut failures = Vec::new();
    for locale in supplemental.keys() {
        let nls = resolve_display_language(Path::new(env!("VSCODE_SRC")), &empty, locale);
        let pack: Value = serde_json::from_slice(&std::fs::read(nls.translations["vscode"].as_str().unwrap()).unwrap()).unwrap();
        let text = std::fs::read_to_string(nls.translations["vscode"].as_str().unwrap()).unwrap();
        let compact: Pack = serde_json::from_str(&text).unwrap();
        let explorer = keyed(&compact, "vs/workbench/contrib/files/browser/views/explorerViewer#treeAriaLabel", "Files Explorer");
        assert!(!explorer.is_empty() && explorer != "Files Explorer", "{locale} explorer accessibility label");
        let modules = pack["contents"].as_object().unwrap();
        assert_eq!(compact.contents.len(), modules.len());
        for (module, messages) in modules {
            let messages = messages.as_object().unwrap();
            assert_eq!(compact.contents[module.as_str()].len(), messages.len());
            for (key, value) in messages {
                assert_eq!(compact.text(module, key), value.as_str(), "{locale} {module}#{key}");
            }
        }
        let translations = translations_from(INDEX, &compact);
        for source in [
            "No matches. Try searching for something else.",
            "Open a folder or workspace first to create workspace or folder settings.",
            "No tests found here",
            "Only files on disk can be run in the terminal",
            "The terminal process \"{0}\" terminated with exit code: {1}.",
            "The terminal process failed to launch: {0}.",
            "The extension '{0}' cannot be installed because it was not found.",
            "Cannot activate the '{0}' extension because it depends on an unknown '{1}' extension.",
            "Failed to save '{0}': {1}",
            "Rename failed to apply edits",
            "Unable to resolve your shell environment: {0}",
            "There is no formatter for '{0}' files installed.",
            "Manage Extension",
            "Forcefully Enable Features",
            "Error applying edit '{0}':\n{1}",
            "The key combination ({0}, {1}) is not a command.",
            "Do you want to clear the history of recently opened editors?",
            "This action is irreversible!",
            "Do you want to save the changes you made to {0}?",
            "Do you want to save the changes to the following {0} files?",
            "Your changes will be lost if you don't save them.",
            "Do you want to restore the contents of '{0}'?",
            "Do you want to delete {0} local history entries?",
            "Are you sure you want to paste {0} lines of text into the terminal?",
            "Do&&n't Save",
            "&&Save All",
            "&&Install Formatter...",
            "All Files",
            "No Extension",
            "Plain Text",
            "Folder path",
            "The folder {0} does not exist. Would you like to create it?",
            "{0} already exists. Are you sure you want to overwrite it?",
            "Could not create folder: {0}",
        ].into_iter().chain(supplemental["zh-cn"].keys().map(String::as_str)) {
            let translated = supplemental[locale].get(source).map(String::as_str).or_else(|| translations.get(source).map(Cow::as_ref));
            if !translated.is_some_and(|text| !text.is_empty() && text != source && arguments(text) == arguments(source)) {
                failures.push(format!("{locale} {source}: {translated:?}"));
            }
        }
    }
    assert!(failures.is_empty(), "{}", failures.join("\n"));
}


#[test]
fn mixed_language_pack_keeps_supported_messages() {
    let pack = Pack::parse(r#"{"contents":{"module":{"key":"译文","empty":"","bad":42},"other":null}}"#).unwrap();
    assert_eq!(keyed(&pack, "module#key", "English"), "译文");
    for key in ["module#empty", "module#bad", "other#key", "missing#key"] {
        assert_eq!(keyed(&pack, key, "English"), "English");
    }
    assert!(Pack::parse("{broken").is_none());
}

#[test]
fn walkthrough_text_and_buttons_follow_every_display_language() {
    use crate::walkthroughs::{Node, Step, built_in};
    let app = Path::new(env!("VSCODE_SRC"));
    let empty = std::env::temp_dir().join(format!("studio-walkthrough-{}", std::process::id()));
    let module = "vs/workbench/contrib/welcomeGettingStarted/common/gettingStartedContent";
    let locales: Value = serde_json::from_str(include_str!("settings.json")).unwrap();
    let english = built_in(app);
    let destinations = |step: &Step| {
        let mut links = step.description.iter().flatten().filter_map(|node| match node {
            Node::Link { href, .. } => Some(href.clone()),
            _ => None,
        }).collect::<Vec<_>>();
        links.sort();
        links
    };
    for locale in locales.as_object().unwrap().keys() {
        let language = resolve_display_language(app, &empty, locale);
        let pack: Value = serde_json::from_slice(&std::fs::read(language.translations["vscode"].as_str().unwrap()).unwrap()).unwrap();
        let messages = &pack["contents"][module];
        let page = "vs/workbench/contrib/welcomeGettingStarted/browser/gettingStarted";
        let labels = &pack["contents"][page];
        let _guard = test_pack::set(json!({(module):messages, (page):labels}));
        let partial = labels["gettingStarted.someStepsComplete"].as_str().unwrap().replace("{0}", "2").replace("{1}", "7");
        let complete = labels["gettingStarted.allStepsComplete"].as_str().unwrap().replace("{0}", "7");
        assert_eq!(walkthrough_progress(2, 7), partial, "{locale}");
        assert_eq!(walkthrough_progress(7, 7), complete, "{locale}");
        let translated = built_in(app);
        let theme = &translated[0].steps[0];
        let expected = messages["gettingStarted.pickColor.description.interpolated"].as_str().unwrap().lines().next().unwrap();
        assert!(matches!(&theme.description[0][0], Node::Text(value) if value == expected), "{locale} {:?}", theme.description);
        let button = crate::walkthroughs::as_button(theme.description.last().unwrap()).unwrap();
        assert_eq!(button.0, messages["titleID"].as_str().unwrap(), "{locale}");
        for (before, after) in english.iter().flat_map(|w| &w.steps).zip(translated.iter().flat_map(|w| &w.steps)) {
            assert_eq!(destinations(before), destinations(after), "{locale} {}", after.id);
            if !destinations(before).is_empty() {
                assert_ne!(before.description, after.description, "{locale} {}", after.id);
            }
            for node in after.description.iter().flatten() {
                if let Node::Text(text) = node {
                    assert!(!text.contains(['\r', '{']), "{locale} {} {text}", after.id);
                }
            }
        }
    }
}
