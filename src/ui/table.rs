//! Shared table geometry for every runtime resource table.
//!
//! The state (sort column, page, "show all") and the click handlers live in
//! `runtime.rs`; this module owns the look and layout so the container, image,
//! volume, network, snapshot and Compose tables cannot drift apart.

use gpui::{AnyElement, Div, SharedString, Stateful, div, prelude::*, px};

use super::arc;
use super::kit::{self, Tooltip};
use super::theme::Theme;

/// `Some(px)` pins a narrow metadata column; `None` shares the rest.
pub type Widths = Option<&'static [Option<f32>]>;

pub fn column(widths: Widths, index: usize) -> Div {
    match widths.and_then(|w| w.get(index).copied().flatten()) {
        Some(w) => div().w(px(w)).flex_none(),
        None => div().flex_1().min_w(px(0.)),
    }
}

/// A sortable header cell. The caller attaches its `on_click` listener because
/// sort state belongs to `Root`.
pub fn header_cell(
    theme: &Theme,
    title: &str,
    index: usize,
    label: &str,
    mark: &str,
    active: bool,
    widths: Widths,
) -> Stateful<Div> {
    column(widths, index)
        .id(SharedString::from(format!("table-{}-sort-{}", title, index)))
        .truncate()
        .cursor_pointer()
        .text_size(px(arc::TEXT_XS))
        .text_color(if active {
            theme.text
        } else {
            theme.text_muted
        })
        .child(format!("{label}{mark}"))
}

/// One row's cells. Long identifiers are truncated visually but keep their
/// full value in a tooltip, exactly like OrbStack's resource rows.
pub fn data_cells(
    theme: &Theme,
    title: &str,
    row: usize,
    values: &[String],
    widths: Widths,
) -> Vec<AnyElement> {
    values
        .iter()
        .enumerate()
        .map(|(i, value)| {
            let full = value.clone();
            let pinned = widths
                .and_then(|w| w.get(i).copied().flatten())
                .is_some();
            column(widths, i)
                .id(SharedString::from(format!(
                    "table-{}-cell-{}-{}",
                    title, row, i
                )))
                .overflow_hidden()
                .truncate()
                .text_size(px(arc::TEXT_XS))
                .font_family(arc::mono())
                .text_color(if pinned {
                    theme.text_muted
                } else {
                    theme.text
                })
                .tooltip(move |window, cx| {
                    Tooltip::view(full.clone().into(), window, cx)
                })
                .child(SharedString::from(value.clone()))
                .into_any_element()
        })
        .collect()
}

/// A row shell: hairline separator, hover highlight when it navigates.
pub fn row_container(
    theme: &Theme,
    title: &str,
    index: usize,
    navigable: bool,
) -> Stateful<Div> {
    let mut line = div()
        .id(SharedString::from(format!("table-{}-row-{}", title, index)))
        .flex()
        .items_center()
        .gap(px(10.))
        .px(px(6.))
        .py(px(7.))
        .rounded(kit::corner(6.))
        .border_b_1()
        .border_color(theme.border_variant);
    if navigable {
        line = line
            .cursor_pointer()
            .hover(|st| st.bg(theme.ghost_hover));
    }
    line
}

/// Semantic icon for a runtime resource table, shared by the heading and the
/// empty state so the two never disagree about what the table holds.
pub fn table_icon(title: &str) -> &'static str {
    match title {
        "镜像" | "本地镜像" => "layers",
        "快照" | "全部快照" => "clock",
        "网络" => "network",
        "卷" | "磁盘占用" => "hard-drive",
        "构建历史" | "构建" => "hammer",
        "Compose 项目" | "Compose" => "workflow",
        "预热池" => "zap",
        "容器" | "全部容器" => "box",
        "进程" | "容器用量" => "activity",
        "事件" | "实时事件" => "scroll-text",
        "操作日志" => "book-open",
        _ => "list",
    }
}

/// The shared card/table header row: title with the record count and an
/// optional action element on the right.
pub fn title_row(
    theme: &Theme,
    title: &'static str,
    count: usize,
    action: Option<AnyElement>,
) -> Div {
    div()
        .flex()
        .items_center()
        .gap(px(8.))
        .child(
            kit::section_title_with_icon(theme, title, Some(count), table_icon(title))
                .flex_1()
                .min_w(px(0.)),
        )
        .children(action)
}
