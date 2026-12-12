//! The display language (mainImpl.ts, base/node/nls.ts): the locale from `--locale`, argv.json `locale` or the OS,
//! the language pack it resolves to, and the workbench strings that pack translates. Upstream looks each message up by
//! module and key. Command Palette items carry the `module#key` of the reference's call (port/tools/ref-commands), and
//! its `nlsKeys` give the keys of the menu bar's items and the views' titles; for a palette item without one, the index
//! of src/vs `localize` calls (build.rs) maps the English message to its module and key. The pack's `vscode`
//! translation file gives the text.

use std::borrow::Cow;
use std::collections::HashMap;
use std::path::Path;
use std::sync::OnceLock;

use config::json::{self, ParseOptions, Segment};
use config::json_edit::{FormattingOptions, apply_edits, set_property};
use exthost::language_packs::Nls;
use serde_json::Value;

const INDEX: &str = include_str!(concat!(env!("OUT_DIR"), "/nls_index.tsv"));

// The index and the loaded pack both live for the life of the window. Only
// escaped literals and native overrides need a second allocation.
type Translations<'a> = HashMap<Cow<'a, str>, Cow<'a, str>>;
static TRANSLATIONS: OnceLock<Translations<'static>> = OnceLock::new();
static RECOMMENDATIONS: OnceLock<Value> = OnceLock::new();
const RECOMMENDATION_MODULE: &str = "vs/workbench/contrib/extensions/browser/extensionRecommendationNotificationService";
static CONTENTS: OnceLock<Pack> = OnceLock::new();

// The bundled packs contain strings only. Storing a full JSON Value at
// every key makes the index much larger than the messages themselves.
#[derive(serde::Deserialize)]
struct Pack {
    contents: HashMap<Box<str>, HashMap<Box<str>, Box<str>>>,
}

impl Pack {
    fn parse(text: &str) -> Option<Self> {
        if let Ok(pack) = serde_json::from_str(text) {
            return Some(pack);
        }
        // Third-party packs can mix strings and unsupported entries. Keep
        // valid translations in those packs, as the old JSON lookup did.
        let mut pack = serde_json::from_str::<Value>(text).ok()?;
        let modules = pack.get_mut("contents")?.as_object_mut()?;
        modules.retain(|_, module| {
            let Some(messages) = module.as_object_mut() else { return false };
            messages.retain(|_, text| text.is_string());
            true
        });
        serde_json::from_value(pack).ok()
    }
}

trait Messages {
    fn text(&self, module: &str, key: &str) -> Option<&str>;
}

impl Messages for Pack {
    fn text(&self, module: &str, key: &str) -> Option<&str> {
        self.contents.get(module)?.get(key).map(Box::as_ref)
    }
}

impl Messages for Value {
    fn text(&self, module: &str, key: &str) -> Option<&str> {
        self[module][key].as_str()
    }
}

/// The window's translations: the language pack's main translation file read through the index.
pub fn init(nls: &Nls) {
    let main = nls.translations.get("vscode").and_then(Value::as_str);
    let Some(text) = main.and_then(|path| std::fs::read_to_string(path).ok()) else { return };
    let Some(pack) = Pack::parse(&text) else { return };
    drop(text);
    let contents = CONTENTS.get_or_init(|| pack);
    let mut translations = translations_from(INDEX, contents);
    // Messages authored by the native workbench have no upstream translation keys.
    let mut notifications: HashMap<String, HashMap<String, String>> =
        serde_json::from_str(include_str!("nls/notifications.json")).expect("bundled notification labels");
    for (source, label) in notifications.remove(&nls.language).unwrap_or_default() {
        translations.insert(Cow::Owned(source), Cow::Owned(label));
    }
    let _ = TRANSLATIONS.set(translations);
    let _ = SETTING_LABELS.set(setting_labels(&nls.language));
    if nls.language == "zh-cn" {
        // Keep scoped overrides out of the shared English-message lookup.
        let mut scoped = serde_json::json!({});
        scoped[RECOMMENDATION_MODULE] = serde_json::json!(contents.contents.get(RECOMMENDATION_MODULE));
        customize_notifications(&mut scoped, &nls.language);
        let _ = RECOMMENDATIONS.set(scoped);
    }
}

fn customize_notifications(contents: &mut Value, language: &str) {
    // Keep the more natural repository wording local to this notification.
    if language == "zh-cn" && let Some(messages) = contents.get_mut(RECOMMENDATION_MODULE).and_then(Value::as_object_mut) {
        for (key, text) in [
            ("recommended", "是否安装{1}推荐的{0}？"),
            ("this repository", "当前仓库"),
            ("extensionFromPublisher", "扩展“{0}”（来自 {1}）"),
            ("extensionsFromPublisher", "扩展（来自 {0}）"),
            ("extensionsFromPublishers", "扩展（来自 {0} 和 {1}）"),
            ("extensionsFromMultiplePublishers", "扩展（来自 {0}、{1} 等发布者）"),
            ("show recommendations", "查看推荐"),
            ("donotShowAgain", "不再为此仓库显示此提示"),
        ] {
            messages.insert(key.into(), Value::from(text));
        }
    }
}

// The upstream Settings editor derives titles from camelCase keys. Its language
// packs translate descriptions, but contain no entry for most derived titles.
static SETTING_LABELS: OnceLock<HashMap<String, String>> = OnceLock::new();

fn setting_labels(language: &str) -> HashMap<String, String> {
    let mut languages: HashMap<String, HashMap<String, String>> =
        serde_json::from_str(include_str!("nls/settings.json")).expect("bundled settings labels");
    languages.remove(language).unwrap_or_default()
}

pub fn setting_label(label: &str) -> String {
    if label.contains(" › ") {
        return label.split(" › ").map(setting_label).collect::<Vec<_>>().join(" › ");
    }
    SETTING_LABELS.get().and_then(|labels| labels.get(label)).cloned().unwrap_or_else(|| localize(label).into_owned())
}

pub fn has_translations() -> bool {
    TRANSLATIONS.get().is_some()
}

pub fn ui(label: &str) -> String {
    localize(label).into_owned()
}

/// A UI label with an exact upstream translation key.
pub fn ui_key(key: &str, label: &str) -> String {
    localize_key(Some(key), label).into_owned()
}

/// The first clickable span in a VS Code formatted hint.
pub fn marked_link(template: &str) -> Option<(&str, &str, &str)> {
    let (prefix, rest) = template.split_once("[[")?;
    let (label, suffix) = rest.split_once("]]")?;
    Some((prefix, label, suffix))
}

pub fn walkthrough_progress(done: usize, total: usize) -> String {
    if done == total {
        format_key(
            "vs/workbench/contrib/welcomeGettingStarted/browser/gettingStarted#gettingStarted.allStepsComplete",
            "All {0} steps complete!",
            &[&done.to_string()],
        )
    } else {
        format_key(
            "vs/workbench/contrib/welcomeGettingStarted/browser/gettingStarted#gettingStarted.someStepsComplete",
            "{0} of {1} steps complete",
            &[&done.to_string(), &total.to_string()],
        )
    }
}

/// Substitute positional arguments in one pass so user text cannot introduce placeholders.
pub fn format_message(source: &str, args: &[&str]) -> String {
    config::service::substitute(&localize(source), args)
}

/// Use the exact upstream module and key for ambiguous labels and nested messages.
pub fn format_key(key: &str, source: &str, args: &[&str]) -> String {
    config::service::substitute(&localize_key(Some(key), source), args)
}

/// Resolve the entire command before splitting off a category. Some editor actions
/// include their category in the translatable title (e.g. Emmet).
pub fn command_title(id: &str, source: &str) -> String {
    if !has_translations() {
        return source.to_owned();
    }
    if let Some(level) = id.strip_prefix("editor.foldLevel").filter(|s| matches!(*s, "1" | "2" | "3" | "4" | "5" | "6" | "7")) {
        return format_message("Fold Level {0}", &[level]);
    }
    if let Cow::Owned(label) = localize(source) {
        return label;
    }
    match source.split_once(": ") {
        Some((category, title)) => format!("{}: {}", ui(category), ui(title)),
        None => source.to_owned(),
    }
}

pub fn setting_description(key: &str, source: &str) -> String {
    if key == "files.autoSave" {
        return localize_key(Some("vs/workbench/contrib/files/browser/files.contribution#autoSave"), source).into_owned();
    }
    if let Cow::Owned(value) = localize(source) {
        return value;
    }
    // Restore placeholders expanded by the configuration registry, then put
    // the original setting references back in the language pack's order.
    if source.contains('`') {
        static REFS: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new(r"`#[^#\s`]+#`").unwrap());
        static CODE: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new(r"`[^`]+`").unwrap());
        for pattern in [&*REFS, &*CODE] {
            let mut refs = Vec::new();
            let template = pattern.replace_all(source, |capture: &regex::Captures| {
                let token = format!("{{{}}}", refs.len());
                refs.push(capture[0].to_owned());
                token
            });
            if let Cow::Owned(mut translated) = localize(&template) {
                for (i, reference) in refs.into_iter().enumerate() {
                    translated = translated.replace(&format!("{{{i}}}"), &reference);
                }
                return translated;
            }
        }
    }
    source.to_owned()
}

/// build.rs emits the module once per source file, on its first indexed call.
fn index_entries(index: &str) -> impl Iterator<Item = (&str, &str, &str)> {
    let mut module = None;
    index.lines().filter_map(move |line| {
        let mut fields = line.splitn(3, '\t');
        let (prefix, key, text) = (fields.next()?, fields.next()?, fields.next()?);
        if !prefix.is_empty() {
            module = Some(prefix);
        }
        Some((module?, key, text))
    })
}

/// English message to translation; the first module translating a message wins.
// shortcut: a message two modules translate differently gets the first module's text; surfaces whose strings carry
// the reference's key use `localize_key` or `localize_in`.
fn translations_from<'a>(index: &'a str, contents: &'a impl Messages) -> Translations<'a> {
    let mut translations = HashMap::new();
    for (module, key, message) in index_entries(index) {
        let Some(translated) = contents.text(module, key).filter(|translated| !translated.is_empty()) else { continue };
        let source = if message.contains('\\') { Cow::Owned(unescape(message)) } else { Cow::Borrowed(message) };
        translations.entry(source).or_insert(Cow::Borrowed(translated));
    }
    translations
}

/// A TypeScript string literal's body as text.
fn unescape(literal: &str) -> String {
    let mut text = String::with_capacity(literal.len());
    let mut chars = literal.chars();
    while let Some(char) = chars.next() {
        if char != '\\' {
            text.push(char);
            continue;
        }
        match chars.next() {
            Some('n') => text.push('\n'),
            Some('t') => text.push('\t'),
            Some('r') => text.push('\r'),
            Some('u') => {
                let hex: String = chars.by_ref().take(4).collect();
                text.extend(u32::from_str_radix(&hex, 16).ok().and_then(char::from_u32));
            }
            Some(other) => text.push(other),
            None => {}
        }
    }
    text
}

/// `localize` of the call `key` (`module#key`) names: the pack's text for it, else `english`; with no key, the
/// English message's text.
pub fn localize_key<'a>(key: Option<&str>, english: &'a str) -> Cow<'a, str> {
    #[cfg(test)]
    if let (Some(key), Some(contents)) = (key, test_pack::CONTENTS.with_borrow(Clone::clone)) {
        return Cow::Owned(keyed(&contents, key, english).into_owned());
    }
    match (key, CONTENTS.get()) {
        (None, _) => localize(english),
        (Some(key), Some(contents)) => {
            let scoped = RECOMMENDATIONS.get().filter(|_| key.split_once('#').is_some_and(|(module, _)| module == RECOMMENDATION_MODULE));
            match scoped {
                Some(overrides) => keyed(overrides, key, english),
                None => keyed(contents, key, english),
            }
        }
        (Some(_), None) => Cow::Borrowed(english),
    }
}

/// `localize` of a menu bar item or a view title: the reference's key for `english` in `scope` (a menu bar menu, view
/// or view container id; port/tools/ref-commands `nlsKeys`), else `english`: a title the reference has no call for,
/// such as a folder's name or an extension's view, stays as it is.
pub fn localize_in<'a>(scope: &str, english: &'a str) -> Cow<'a, str> {
    #[cfg(test)]
    if let Some(contents) = test_pack::CONTENTS.with_borrow(Clone::clone) {
        return Cow::Owned(scoped(&contents, scope, english).into_owned());
    }
    match CONTENTS.get() {
        Some(contents) => scoped(contents, scope, english),
        None => Cow::Borrowed(english),
    }
}

fn scoped<'a>(contents: &impl Messages, scope: &str, english: &'a str) -> Cow<'a, str> {
    // The Manage popup is outside the menu bar captured by ref-commands.
    let key = match (scope, english) {
        ("workbench.view.testing", "Testing") => Some("vs/workbench/contrib/testing/browser/testing.contribution#test"),
        ("GlobalActivity", "Command Palette...") => Some("vs/workbench/contrib/quickaccess/browser/quickAccess.contribution#commandPalette"),
        ("GlobalActivity", "Profiles") => Some("vs/workbench/contrib/userDataProfile/browser/userDataProfile#manage profiles"),
        ("GlobalActivity", "Settings") => Some("vs/workbench/contrib/preferences/browser/preferences.contribution#settings"),
        ("GlobalActivity", "Extensions") => Some("vs/workbench/contrib/extensions/browser/extensions.contribution#showExtensions"),
        ("GlobalActivity", "Keyboard Shortcuts") => Some("vs/workbench/contrib/preferences/browser/preferences.contribution#keyboardShortcuts"),
        ("GlobalActivity", "Snippets") => Some("vs/workbench/contrib/snippets/browser/commands/configureSnippets#userSnippets"),
        ("GlobalActivity", "Tasks") => Some("vs/workbench/contrib/tasks/browser/task.contribution#tasks"),
        ("GlobalActivity", "Themes") => Some("vs/workbench/contrib/themes/browser/themes.contribution#themes"),
        ("GlobalActivity", "Layout Density") => Some("vs/workbench/contrib/modernUI/browser/modernUI.contribution#layoutDensity"),
        ("LayoutDensityMenu", "Default") => Some("vs/workbench/browser/actions/layoutActions#layoutDensityDefault"),
        ("LayoutDensityMenu", "Compact") => Some("vs/workbench/browser/actions/layoutActions#layoutDensityCompact"),
        ("ThemesSubMenu", "Color Theme") => Some("vs/workbench/contrib/themes/browser/themes.contribution#selectTheme.label"),
        ("ThemesSubMenu", "File Icon Theme") => Some("vs/workbench/contrib/themes/browser/themes.contribution#selectIconTheme.label"),
        ("ThemesSubMenu", "Product Icon Theme") => Some("vs/workbench/contrib/themes/browser/themes.contribution#selectProductIconTheme.label"),
        _ => crate::command_palette::REFERENCE["nlsKeys"][scope][english].as_str(),
    };
    match key {
        Some(key) => keyed(contents, key, english),
        None => Cow::Borrowed(english),
    }
}

fn keyed<'a>(contents: &impl Messages, key: &str, english: &'a str) -> Cow<'a, str> {
    let (module, key) = key.split_once('#').expect("a module#key");
    match contents.text(module, key).filter(|translated| !translated.is_empty()) {
        Some(translated) => Cow::Owned(translated.to_owned()),
        None => Cow::Borrowed(english),
    }
}

/// `localize`: the active language pack's text for an English workbench message.
pub(crate) fn localize(english: &str) -> Cow<'_, str> {
    match TRANSLATIONS.get().and_then(|translations| translations.get(english)) {
        Some(translated) => Cow::Owned(translated.to_string()),
        None => Cow::Borrowed(english),
    }
}

/// `getUserDefinedLocale` then `app.getLocale()`: `--locale`, argv.json `locale`, else the OS's first preferred
/// language, lowercased; Chinese becomes zh-cn or zh-tw (`processZhLocale`).
pub fn user_locale(locale_flag: Option<&str>, argv_file: &Path) -> String {
    let argv_locale = || {
        let content = std::fs::read_to_string(argv_file).ok()?;
        let argv = json::parse(&content, &mut Vec::new(), ParseOptions::default())?;
        argv["locale"].as_str().map(str::to_owned)
    };
    match locale_flag.map(str::to_owned).or_else(argv_locale) {
        Some(locale) if !locale.trim().is_empty() => normalize_locale(&locale),
        _ => system_locale(),
    }
}

pub fn system_locale() -> String {
    normalize_locale(&os_locale())
}

fn normalize_locale(raw: &str) -> String {
    let locale = raw.trim().to_ascii_lowercase().replace('_', "-");
    process_zh_locale(&locale)
}

/// The first window has no languagepacks.json yet. Read only the selected built-in manifest,
/// without scan_extension (which would initialize the process language to English).
pub fn resolve_display_language(app_root: &Path, user_data: &Path, locale: &str) -> Nls {
    let installed = exthost::language_packs::resolve_nls(user_data, locale);
    if installed.language != "en" {
        return installed;
    }
    let (language, suffix) = match locale.split('-').next().unwrap_or_default() {
        "zh" if locale == "zh-cn" => ("zh-cn", "zh-hans"),
        "zh" => ("zh-tw", "zh-hant"),
        "pt" => ("pt-br", "pt-BR"),
        id @ ("cs" | "de" | "es" | "fr" | "it" | "ja" | "ko" | "pl" | "ru" | "tr") => (id, id),
        _ => return installed,
    };
    let folder = if crate::product::is_bundled(app_root) {
        app_root.join("extensions")
    } else {
        Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../port/extensions")).to_owned()
    };
    let location = folder.join(format!("vscode-language-pack-{suffix}"));
    let Some(manifest) = std::fs::read(location.join("package.json")).ok().and_then(|data| serde_json::from_slice::<Value>(&data).ok()) else { return installed };
    let pack = exthost::scan::ScannedExtension { id: format!("MS-CEINTL.vscode-language-pack-{suffix}"), location, description: manifest.into() };
    let packs = exthost::language_packs::language_packs_from(&[pack]);
    let Some(translations) = packs.get(language).and_then(|pack| pack["translations"].as_object()) else { return installed };
    if !translations.get("vscode").and_then(Value::as_str).is_some_and(|file| Path::new(file).is_file()) {
        return installed;
    }
    Nls { user_locale: locale.into(), language: language.into(), translations: translations.clone() }
}

#[cfg(target_os = "macos")]
fn os_locale() -> String {
    let languages = objc2_foundation::NSLocale::preferredLanguages();
    languages.firstObject().map_or_else(|| "en".to_owned(), |language| language.to_string())
}

/// Chromium's locale on Linux: the first of `LC_ALL`, `LC_MESSAGES` and `LANG` that is set, `C` and `POSIX` as en-US.
#[cfg(target_os = "linux")]
fn os_locale() -> String {
    let variable = ["LC_ALL", "LC_MESSAGES", "LANG"].into_iter().find_map(|key| std::env::var(key).ok().filter(|value| !value.is_empty()));
    let locale = variable.as_deref().unwrap_or("C").split(['.', '@']).next().unwrap_or_default();
    match locale {
        "" | "C" | "POSIX" => "en-US".to_owned(),
        locale => locale.replace('_', "-"),
    }
}

/// Chromium's locale on Windows: the first of the user's preferred UI languages (`GetUserPreferredUILanguages`).
#[cfg(target_os = "windows")]
fn os_locale() -> String {
    use windows_sys::Win32::Globalization::{GetUserPreferredUILanguages, MUI_LANGUAGE_NAME};
    let (mut count, mut length) = (0, 0);
    // SAFETY: a null buffer asks for the length, written to `length`.
    if unsafe { GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &mut count, std::ptr::null_mut(), &mut length) } == 0 {
        return "en-US".to_owned();
    }
    let mut buffer = vec![0u16; length as usize];
    // SAFETY: `buffer` holds the `length` units the first call asked for.
    if unsafe { GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &mut count, buffer.as_mut_ptr(), &mut length) } == 0 {
        return "en-US".to_owned();
    }
    let first = buffer.split(|&unit| unit == 0).next().unwrap_or_default();
    if first.is_empty() { "en-US".to_owned() } else { String::from_utf16_lossy(first) }
}

pub fn process_zh_locale(locale: &str) -> String {
    if locale == "zh" {
        return "zh-cn".into();
    }
    if !locale.starts_with("zh-") {
        return locale.to_owned();
    }
    match locale.split('-').nth(1) {
        Some("hans" | "cn" | "sg" | "my") => "zh-cn".into(),
        _ => "zh-tw".into(),
    }
}

/// localeService.ts `writeLocaleValue`: argv.json `locale` set, or removed for `None`.
pub fn write_argv_locale(argv_file: &Path, locale: Option<&str>, options: impl FnOnce(&str) -> FormattingOptions) -> std::io::Result<()> {
    let content = std::fs::read_to_string(argv_file).unwrap_or_default();
    let value = locale.map(Value::from);
    let edits = set_property(&content, &[Segment::Key("locale".into())], value.as_ref(), &options(&content));
    if let Some(folder) = argv_file.parent() {
        std::fs::create_dir_all(folder)?;
    }
    std::fs::write(argv_file, apply_edits(&content, &edits))
}

/// A language pack for tests: the window's pack is a process-wide `OnceLock`, set once at startup.
#[cfg(test)]
pub mod test_pack {
    use std::cell::RefCell;

    use serde_json::Value;

    thread_local! {
        pub(super) static CONTENTS: RefCell<Option<Value>> = const { RefCell::new(None) };
    }

    /// Answers `localize_key` and `localize_in` from the pack's `contents` on this thread (gpui tests run on one)
    /// until the guard drops.
    pub fn set(contents: Value) -> impl Drop {
        CONTENTS.set(Some(contents));
        Reset
    }

    struct Reset;

    impl Drop for Reset {
        fn drop(&mut self) {
            CONTENTS.set(None);
        }
    }
}

#[cfg(test)]
mod tests;
