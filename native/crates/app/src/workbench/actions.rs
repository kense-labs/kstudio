//! Workbench actions in the command registry under their upstream ids: close, save and revert of the
//! editor group (editorActions.ts, fileActions.ts, fileCommands.ts).

use std::collections::{HashMap, HashSet, VecDeque};

use futures::channel::oneshot;
use gpui::{Context, Window};
use serde_json::{Value, json};

use super::Workbench;
use super::lifecycle::ConfirmResult;
use super::host_requests::uri_parts;
use super::search_editor_view::SEARCH_EDITOR_SCHEME;
use crate::commands::Outcome;
use crate::host_sync::tab_id;

/// `MAX_CONFIRM_FILES` of platform/dialogs/common/dialogs.ts.
const MAX_CONFIRM_FILES: usize = 10;
/// editorService.ts `ACTIVE_GROUP`, as a `viewColumn` of `$moveTab`.
const ACTIVE_GROUP_COLUMN: i64 = -1;

impl Workbench {
    pub(super) fn register_workbench_actions(&mut self) {
        for (id, step) in [("workbench.action.zoomIn", 1), ("workbench.action.zoomOut", -1), ("workbench.action.zoomReset", 0)] {
            self.commands.register(id, move |workbench, _, window, cx| {
                workbench.change_window_zoom(step, window, cx);
                Outcome::done()
            });
        }
        // fileCommands.ts: the editor an Open Editors row or a tab passes, else the active one.
        self.commands.register("workbench.action.files.save", |workbench, args, _, cx| {
            workbench.with_save_target(&args, |workbench| {
                let saves = workbench.context_editor(&args).map(|index| workbench.save_editor(index, cx));
                when_saved(saves.into_iter().collect(), |_| Value::Null, cx)
            })
        });
        // `saveAll` in fileCommands.ts (Alt+Cmd+S), the next in openEditorsView.ts.
        for id in ["saveAll", "workbench.action.files.saveAll"] {
            self.commands.register(id, |workbench, _, _, cx| {
                // Settings edits do not mark the virtual editor dirty.
                workbench.save_settings_input(cx);
                let saves = workbench.save_all_editors(true, cx);
                when_saved(saves, |_| Value::Null, cx)
            });
        }
        // fileCommands.ts Save All Files leaves untitled working copies alone.
        self.commands.register("workbench.action.files.saveFiles", |workbench, _, _, cx| {
            let settings = workbench.save_settings_input(cx);
            let saves = workbench.save_all_editors(false, cx);
            when_saved(saves, move |ok| Value::Bool(settings && ok), cx)
        });
        self.commands.register("workbench.action.toggleAutoSave", |workbench, _, _, cx| {
            workbench.toggle_auto_save();
            cx.notify();
            Outcome::done()
        });
        self.commands.register("workbench.action.files.revert", |workbench, args, _, cx| {
            if let Some(index) = workbench.context_editor(&args) {
                workbench.revert_and_close_untitled(vec![index], cx);
            }
            Outcome::done()
        });
        self.commands.register("_workbench.open", |workbench, args, window, cx| match &args[..] {
            [resource @ Value::Object(_), rest @ ..] => {
                let column_and_options = rest.first().cloned().unwrap_or_default();
                // editorCommands.ts: without options or a numeric column the opener service opens it, whose
                // EditorOpener reads a `#L<line>,<column>` fragment as the selection.
                if !column_and_options[0].is_number() && column_and_options[1].is_null() && resource["fragment"].as_str().is_some_and(|fragment| !fragment.is_empty()) {
                    if let Ok(uri) = crate::uri::Uri::from_json(resource) {
                        let (selection, uri) = super::opener::extract_selection(uri);
                        return workbench.open_with_resolver(&uri.to_json(), None, json!({ "selection": selection }), window, cx);
                    }
                }
                let mut options = mixin_open_context(rest.get(2), column_and_options[1].clone());
                if !column_and_options[0].is_null() {
                    options["position"] = column_and_options[0].clone();
                }
                let override_id = options["override"].as_str().map(str::to_owned);
                workbench.open_with_resolver(resource, override_id.as_deref(), options, window, cx)
            }
            _ => workbench.api_open_editor_resolving(args, window, cx),
        });
        self.commands.register("_workbench.openWith", |workbench, args, window, cx| {
            // `{ pinned: true, ...optionsArg }`
            let mut options = json!({ "pinned": true });
            if let Some(Value::Object(given)) = args.get(2).map(|column_and_options| &column_and_options[1]) {
                options.as_object_mut().expect("an object").extend(given.clone());
            }
            if let Some(column) = args.get(2).map(|column_and_options| &column_and_options[0]).filter(|column| !column.is_null()) {
                options["position"] = column.clone();
            }
            let resource = args.first().cloned().unwrap_or(Value::Null);
            let view_type = args.get(1).and_then(Value::as_str).unwrap_or("default").to_owned();
            workbench.open_with_resolver(&resource, Some(&view_type), options, window, cx)
        });
        self.commands.register("reopenActiveEditorWith", |workbench, args, window, cx| {
            workbench.reopen_active_editor_with(args.first().and_then(Value::as_str).map(str::to_owned), window, cx)
        });
        self.commands.register("workbench.action.reopenWithEditor", |workbench, _, window, cx| workbench.reopen_active_editor_with(None, window, cx));
        self.commands.register("workbench.action.reopenTextEditor", |workbench, _, window, cx| workbench.reopen_active_editor_with(Some(super::custom_editors::TEXT_EDITOR_ID.to_owned()), window, cx));
        self.commands.register("explorer.openWith", |workbench, args, window, cx| {
            if let Some(resource) = workbench.resource_for_command(&args, window) {
                workbench.show_open_with_picker_for(&resource, window, cx);
            }
            Outcome::done()
        });
        self.commands.register("vscode.open", |workbench, args, window, cx| workbench.execute_command("_workbench.open", args.into_iter().take(1).collect(), window, cx));
        self.commands.register("_workbench.revertAllDirty", |workbench, _, _, cx| {
            for group in workbench.editors.group_ids_mru() {
                workbench.with_group(group, |workbench| {
                    let dirty = workbench.dirty_editors();
                    workbench.revert_and_close_untitled(dirty, cx);
                });
            }
            workbench.revert_dirty_notebooks(cx);
            Outcome::done()
        });
        self.commands.register("workbench.action.closeAllEditors", |workbench, _, window, cx| workbench.close_all_editors(window, cx));
        // editorCommands.ts: the group's mass closes leave its sticky editors (`excludeSticky: true`).
        self.commands.register("workbench.action.closeEditorsInGroup", |workbench, _, window, cx| workbench.close_editors(workbench.non_sticky_editors(), window, cx));
        // editorCommands.ts: these act on the editor a tab's context menu passes, else the active one.
        self.commands.register("workbench.action.closeActiveEditor", |workbench, args, window, cx| workbench.close_editor_handler(false, args, window, cx));
        self.commands.register("workbench.action.closeActivePinnedEditor", |workbench, args, window, cx| workbench.close_editor_handler(true, args, window, cx));
        self.commands.register("workbench.action.closeOtherEditors", |workbench, args, window, cx| {
            let Some(index) = workbench.context_editor(&args) else { return Outcome::done() };
            workbench.editors.pin(index);
            let others = workbench.non_sticky_editors().into_iter().filter(|other| *other != index).collect();
            workbench.close_editors(others, window, cx)
        });
        self.commands.register("workbench.action.closeEditorsToTheRight", |workbench, args, window, cx| {
            let Some(index) = workbench.context_editor(&args) else { return Outcome::done() };
            if let Some(active) = workbench.editors.active_index() {
                workbench.editors.pin(active);
            }
            let right = workbench.non_sticky_editors().into_iter().filter(|other| *other > index).collect();
            workbench.close_editors(right, window, cx)
        });
        // `closeEditors({ savedOnly: true })`: dirty editors stay, so nothing asks.
        self.commands.register("workbench.action.closeUnmodifiedEditors", |workbench, _, window, cx| {
            let saved = workbench.non_sticky_editors().into_iter().filter(|index| !workbench.tab_is_dirty(*index)).collect();
            workbench.close_editors(saved, window, cx)
        });
        // breadcrumbsControl.ts `CopyBreadcrumbPath`: the active editor's symbol path, `breadcrumbs.symbolPathSeparator` between.
        self.commands.register("breadcrumbs.copyPath", |workbench, _, _, cx| {
            let Some(editor) = workbench.editors.active() else { return Outcome::done() };
            let labels: Vec<String> = workbench.breadcrumb_symbols(editor).into_iter().filter(|(kind, _)| kind.is_some()).map(|(_, name)| name).collect();
            if !labels.is_empty() {
                let separator = workbench.setting("breadcrumbs.symbolPathSeparator");
                cx.write_to_clipboard(gpui::ClipboardItem::new_string(labels.join(separator.as_str().unwrap_or("."))));
            }
            Outcome::done()
        });
        self.commands.register("workbench.action.pinEditor", |workbench, args, _, cx| {
            if let Some(index) = workbench.context_editor(&args) {
                workbench.editors.stick(index);
                workbench.editors_changed(cx);
            }
            Outcome::done()
        });
        self.commands.register("workbench.action.unpinEditor", |workbench, args, _, cx| {
            if let Some(index) = workbench.context_editor(&args) {
                workbench.editors.unstick(index);
                workbench.editors_changed(cx);
            }
            Outcome::done()
        });
        self.commands.register("workbench.action.keepEditor", |workbench, args, _, cx| {
            if let Some(index) = workbench.context_editor(&args) {
                workbench.editors.pin(index);
                workbench.editors_changed(cx);
            }
            Outcome::done()
        });
    }

    /// mainThreadWorkspace.ts `$save`: the editors of `uri` saved even when clean (`force`); the URI once saved.
    pub(crate) fn save_resource(&mut self, uri: &Value, cx: &mut Context<Self>) -> Outcome {
        self.save_resource_with_options(uri, false, cx)
    }

    pub(crate) fn save_resource_with_options(&mut self, uri: &Value, save_as: bool, cx: &mut Context<Self>) -> Outcome {
        let Ok((scheme, path)) = uri_parts(uri) else { return Outcome::done() };
        let Some((group, index)) = self.editors.group_ids_mru().into_iter().find_map(|group| {
            self.group_editors(group).iter().position(|tab| self.editors.editor_model(tab).document().is(scheme, &path)).map(|index| (group, index))
        }) else { return Outcome::done() };
        let editor = self.editors.editor_model(&self.group_editors(group)[index]);
        if (scheme == "untitled" && !editor.text_model().associated_file) || (save_as && matches!(scheme, "file" | "untitled")) {
            return self.pick_resource_destination(group, scheme.to_owned(), path, cx);
        }
        let saved = self.with_group(group, |wb| wb.save_editor(index, cx));
        let result = if scheme == "untitled" { crate::editor::uri_value("file", &path) } else { uri.clone() };
        when_saved(vec![saved], move |ok| if ok { result } else { Value::Null }, cx)
    }

    /// mainThreadWorkspace.ts `$saveAll`: the dirty editors, untitled ones only with `include_untitled`; true once
    /// every one is saved.
    pub(crate) fn save_all(&mut self, include_untitled: bool, cx: &mut Context<Self>) -> Outcome {
        let saves = self.save_all_editors(include_untitled, cx);
        when_saved(saves, Value::Bool, cx)
    }

    /// editorService.ts `saveAll`: the dirty editors of every group, untitled ones only with `include_untitled`.
    pub(super) fn save_all_editors(&mut self, include_untitled: bool, cx: &mut Context<Self>) -> Vec<oneshot::Receiver<bool>> {
        let tabs = self.dirty_editors_in_groups();
        let notebooks = self.host.notebooks.models.iter().filter(|model| model.dirty).map(|model| model.uri_string()).collect();
        self.save_batch(tabs, notebooks, include_untitled, cx)
    }

    pub(super) fn save_group_editors(&mut self, cx: &mut Context<Self>) -> Vec<oneshot::Receiver<bool>> {
        let group = self.editors.id;
        let tabs = self.editors.group_indices_by_recency(group).into_iter().filter(|&i| self.tab_is_dirty(i)).map(|i| (group, i)).collect();
        self.save_batch(tabs, Vec::new(), true, cx)
    }

    /// editorService.ts save: start ordinary writes together, then resolve one draft at a time.
    /// Queued tabs can move while a picker is open, so never retain their positions across an await.
    fn save_batch(&mut self, tabs: Vec<(u32, usize)>, mut notebooks: Vec<String>, include_untitled: bool, cx: &mut Context<Self>) -> Vec<oneshot::Receiver<bool>> {
        enum Draft {
            Text(u32, u32),
            Notebook(String),
        }
        let mut writes = Vec::new();
        let mut drafts = Vec::new();
        for (group, index) in tabs {
            let tab = &self.group_editors(group)[index];
            let tab_id = tab.model_id;
            let editor = self.editors.editor_model(tab);
            let document = editor.document();
            if document.scheme == crate::notebook::NOTEBOOK_EDITOR_SCHEME {
                notebooks.push(document.path.to_string_lossy().into_owned());
            } else if document.scheme == "untitled" {
                if include_untitled {
                    drafts.push(Draft::Text(group, tab_id));
                }
            } else {
                drop(document);
                writes.push(self.with_group(group, |wb| wb.save_editor(index, cx)));
            }
        }
        let mut seen = HashSet::new();
        for key in notebooks {
            if !seen.insert(key.clone()) {
                continue;
            }
            if self.host.notebooks.model(&key).is_some_and(|model| model.uri["scheme"] == "untitled") {
                if include_untitled {
                    drafts.push(Draft::Notebook(key));
                }
            } else {
                writes.push(self.save_notebook(&key, cx));
            }
        }
        if drafts.is_empty() {
            return writes;
        }
        let (sender, receiver) = oneshot::channel();
        cx.spawn(async move |wb, cx| {
            let mut ok = futures::future::join_all(writes).await.into_iter().all(|result| result == Ok(true));
            for draft in drafts {
                let saved = wb.update(cx, |wb, cx| match draft {
                    Draft::Text(group, id) => {
                        let index = wb.group_editors(group).iter().position(|tab| tab.model_id == id && wb.editors.editor_model(tab).is_dirty())?;
                        Some(wb.with_group(group, |wb| wb.save_editor(index, cx)))
                    }
                    Draft::Notebook(key) => {
                        wb.host.notebooks.model(&key).filter(|model| model.dirty)?;
                        Some(wb.save_notebook_editor(&key, cx))
                    }
                });
                match saved {
                    Ok(None) => continue,
                    Ok(Some(result)) => {
                        if result.await == Ok(true) {
                            continue;
                        }
                    }
                    Err(_) => {}
                }
                ok = false;
                break;
            }
            let _ = sender.send(ok);
        }).detach();
        vec![receiver]
    }

    pub(super) fn dirty_editors(&self) -> Vec<usize> {
        (0..self.editors.editors.len()).filter(|index| self.editors.tab_model(*index).is_dirty()).collect()
    }

    /// The dirty editors of every group as (group, index in the group), each working copy once: a file open in two
    /// groups is one model.
    pub(super) fn dirty_editors_in_groups(&self) -> Vec<(u32, usize)> {
        let mut seen = HashSet::new();
        let mut dirty = Vec::new();
        for group in self.editors.group_ids_mru() {
            let tabs = self.group_editors(group);
            for index in self.editors.group_indices_by_recency(group) {
                let editor = self.editors.editor_model(&tabs[index]);
                if !editor.is_dirty() {
                    continue;
                }
                let document = editor.document();
                if seen.insert((document.scheme.clone(), document.path.clone())) {
                    dirty.push((group, index));
                }
            }
        }
        dirty
    }

    /// The editors of `group` in tab order, the active group's included.
    pub(super) fn group_editors(&self, group: u32) -> &[crate::editor::OpenEditor] {
        self.editors.group(group).map_or(&self.editors.editors, |group| &group.editors)
    }

    /// dirtyFilesIndicator.ts: the explorer's badge counts the dirty working copies, each resource once (a split
    /// editor's copy in another group is the same working copy), notebooks included.
    pub(super) fn dirty_working_copy_count(&self) -> u64 {
        let text_editors = self.editors.all_editors().filter(|editor| editor.document().scheme != crate::notebook::NOTEBOOK_EDITOR_SCHEME);
        let mut resources: Vec<_> = text_editors.filter(|editor| editor.is_dirty()).map(|editor| (editor.document().scheme.clone(), editor.document().path.clone())).collect();
        resources.sort_unstable();
        resources.dedup();
        let notebooks = self.host.notebooks.models.iter().filter(|model| model.dirty).count();
        (resources.len() + notebooks) as u64
    }

    /// The active group's editors after its sticky ones (`getEditors(SEQUENTIAL, { excludeSticky: true })`).
    fn non_sticky_editors(&self) -> Vec<usize> {
        (self.editors.sticky_count()..self.editors.editors.len()).collect()
    }

    /// editorCommands.ts `closeEditorHandler`: from a keybinding or a menu without context, a sticky active editor
    /// stays (`workbench.editor.preventPinnedEditorClose` `keyboard` or `keyboardAndMouse`) and the most recent
    /// non-sticky editor of its group, else of any group, opens instead.
    fn close_editor_handler(&mut self, force_close_sticky: bool, args: Vec<Value>, window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        let prevent = self.setting("workbench.editor.preventPinnedEditorClose");
        let keep_sticky = !force_close_sticky && args.is_empty() && matches!(prevent.as_str(), Some("keyboard" | "keyboardAndMouse"));
        if keep_sticky && self.editors.active_tab().is_some_and(|editor| editor.sticky) {
            for group in self.editors.group_ids_mru() {
                let next = self.editors.group_editors_by_recency(group).into_iter().find(|editor| !editor.sticky).map(|editor| editor.model_id);
                let Some(model_id) = next else { continue };
                self.focus_group(group, window, cx);
                let index = self.editors.editors.iter().position(|editor| editor.model_id == model_id).expect("the group's editor");
                self.editors.activate(index);
                self.editors_changed(cx);
                return Outcome::done();
            }
        }
        let Some(index) = self.context_editor(&args) else { return Outcome::done() };
        if keep_sticky && self.editors.editors[index].sticky {
            return Outcome::done();
        }
        self.close_editors(vec![index], window, cx)
    }

    /// editorActions.ts `CloseAllEditorsAction`: every group closes its editors, the active one last.
    pub(super) fn close_all_editors(&mut self, window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        self.leave_panel_group();
        // `pop` takes the least recent group first.
        let groups = self.editors.group_ids_mru();
        let keep = self.editors.id;
        self.close_editors_in_groups(groups, keep, window, cx)
    }

    /// mainThreadEditorTabs.ts `$moveTab`: the tab moves inside its group and is pinned; `index` past the tabs
    /// moves it last.
    pub(crate) fn move_tab(&mut self, id: &str, index: i64, view_column: i64, cx: &mut Context<Self>) -> Outcome {
        let Some((group, from)) = self.find_tab(id) else {
            return Outcome::error(format!("Attempted to close tab with id {id} which does not exist"));
        };
        let columns = self.groups_in_grid_order();
        // editorGroupColumn.ts `columnToEditorGroup`: a column past the last adds a group beside it.
        let target = match view_column {
            ACTIVE_GROUP_COLUMN => self.editors.id,
            column if (column as usize) < columns.len() => columns[column as usize],
            _ => self.add_group_beside(self.side_by_side_direction()),
        };
        if target == group {
            self.with_group(group, |workbench| {
                let len = workbench.editors.editors.len() as i64;
                let index = if index < 0 || index > len { len } else { index };
                workbench.editors.move_editor(from, index as usize);
            });
        } else {
            let editor = self.with_group(group, |workbench| workbench.editors.take_editor(from));
            let model = editor.model_id;
            self.with_group(target, |workbench| {
                let len = workbench.editors.editors.len() as i64;
                let index = if index < 0 || index > len { len } else { index };
                workbench.insert_moved_editor(editor);
                // `moveEditor(..., { index })`: the moved tab lands at the host's index, not after the active one.
                // A sticky editor stays sticky (`sticky: isSticky` of the move), at most last among the sticky ones.
                if let Some(at) = workbench.editors.editors.iter().position(|open| open.model_id == model) {
                    let last = if workbench.editors.editors[at].sticky { workbench.editors.sticky_count() - 1 } else { workbench.editors.editors.len() - 1 };
                    workbench.editors.move_editor(at, (index as usize).min(last));
                }
            });
            self.close_group_if_empty(group);
        }
        self.editors_changed(cx);
        Outcome::done()
    }

    /// The group and index of the tab the host names `id`.
    fn find_tab(&self, id: &str) -> Option<(u32, usize)> {
        self.groups_in_grid_order().into_iter().find_map(|group| {
            let (editors, _) = self.editors.group_tabs(group);
            editors.iter().position(|editor| tab_id(group, editor) == id).map(|index| (group, index))
        })
    }

    /// mainThreadEditorTabs.ts `$closeTab`: the tabs named by `tab_ids` close group by group as `closeEditors` closes
    /// them, dirty ones after the save prompt; true when every group closed all of its.
    pub(crate) fn close_tabs(&mut self, tab_ids: &[Value], window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        let mut closes: Vec<(u32, HashSet<u32>)> = Vec::new();
        for (group, index) in tab_ids.iter().filter_map(|id| self.find_tab(id.as_str()?)) {
            let id = self.group_editors(group)[index].model_id;
            match closes.iter_mut().find(|(found, _)| *found == group) {
                Some((_, ids)) => { ids.insert(id); }
                None => closes.push((group, HashSet::from([id]))),
            }
        }
        self.close_in_each_group(closes.into(), window, cx)
    }

    /// mainThreadEditorTabs.ts `$closeGroup`: each group closes all its editors, then closes as an empty group does.
    pub(crate) fn close_groups(&mut self, group_ids: &[Value], window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        let groups = self.groups_in_grid_order();
        let closes = group_ids.iter().filter_map(Value::as_u64).map(|id| id as u32).filter(|id| groups.contains(id)).map(|group| (group, self.group_editors(group).iter().map(|tab| tab.model_id).collect()));
        self.close_in_each_group(closes.collect(), window, cx)
    }

    /// The groups in `closes` one after another, each waiting for the previous one's save prompt.
    fn close_in_each_group(&mut self, mut closes: VecDeque<(u32, HashSet<u32>)>, window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        let Some((group, ids)) = closes.pop_front() else { return Outcome::Ready(Ok(Value::Bool(true))) };
        if !self.groups_in_grid_order().contains(&group) {
            return self.close_in_each_group(closes, window, cx);
        }
        let indices = self.group_editors(group).iter().enumerate().filter_map(|(i, tab)| ids.contains(&tab.model_id).then_some(i)).collect();
        self.focus_group(group, window, cx);
        match self.close_and_report(indices, window, cx) {
            Outcome::Ready(Ok(Value::Bool(true))) => self.close_in_each_group(closes, window, cx),
            Outcome::Ready(result) => Outcome::Ready(result),
            Outcome::Pending(closing) => {
                let (sender, receiver) = oneshot::channel();
                cx.spawn_in(window, async move |workbench, cx| {
                    if closing.await != Ok(Ok(Value::Bool(true))) {
                        let _ = sender.send(Ok(Value::Bool(false)));
                        return;
                    }
                    let rest = workbench.update_in(cx, |workbench, window, cx| workbench.close_in_each_group(closes, window, cx));
                    let result = match rest {
                        Ok(Outcome::Ready(result)) => result,
                        Ok(Outcome::Pending(rest)) => rest.await.unwrap_or(Ok(Value::Bool(false))),
                        Err(_) => Ok(Value::Bool(false)),
                    };
                    let _ = sender.send(result);
                })
                .detach();
                Outcome::Pending(receiver)
            }
        }
    }

    /// `close_editors`, answering whether every editor at `indices` closed (a Cancel keeps them).
    pub(super) fn close_and_report(&mut self, indices: Vec<usize>, window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        let models: HashSet<u32> = indices.iter().map(|index| self.editors.editors[*index].model_id).collect();
        let all_closed = move |workbench: &Workbench| !workbench.editors.all_tabs().any(|editor| models.contains(&editor.model_id) || editor.saved_from.is_some_and(|id| models.contains(&id)));
        match self.close_editors(indices, window, cx) {
            Outcome::Ready(_) => Outcome::Ready(Ok(Value::Bool(all_closed(self)))),
            Outcome::Pending(closing) => {
                let (sender, receiver) = oneshot::channel();
                cx.spawn(async move |workbench, cx| {
                    let _ = closing.await;
                    let closed = workbench.read_with(cx, |workbench, _| all_closed(workbench)).unwrap_or(false);
                    let _ = sender.send(Ok(Value::Bool(closed)));
                })
                .detach();
                Outcome::Pending(receiver)
            }
        }
    }

    /// `AbstractCloseAllAction.run` and `handleDirtyClosing`: dirty editors among `indices` ask to save first,
    /// except one still open in another group (`isOpenedInOtherGroup`); Cancel keeps every editor open.
    pub(super) fn close_editors(&mut self, mut indices: Vec<usize>, window: &mut Window, cx: &mut Context<Self>) -> Outcome {
        indices.sort_unstable();
        indices.dedup();
        let dirty: Vec<usize> = indices.iter().copied().filter(|index| self.tab_is_dirty(*index) && !self.tab_is_opened_in_other_group(*index)).collect();
        // showSaveConfirm answers Don't Save without a dialog while extension tests run.
        if dirty.is_empty() || self.skip_dialogs {
            self.discard_and_close(&dirty, &indices, cx);
            return Outcome::done();
        }
        let names: Vec<String> = dirty.iter().map(|index| self.editor_name(&self.editors.editors[*index])).collect();
        let answer = self.show_save_confirm(&names, window, cx);
        let group = self.editors.id;
        let requested: HashSet<_> = indices.iter().map(|&i| self.editors.editors[i].model_id).collect();
        let confirmed: HashMap<_, _> = dirty.iter().map(|&i| {
            let tab = &self.editors.editors[i];
            (tab.model_id, self.tab_version(i))
        }).collect();
        let (sender, receiver) = oneshot::channel();
        cx.spawn_in(window, async move |workbench, cx| {
            let answer = answer.await.unwrap_or(ConfirmResult::Cancel);
            if answer != ConfirmResult::Cancel {
                let start = workbench.update(cx, |wb, cx| wb.in_close_group(group, |wb| {
                    wb.confirm_close(&requested, &confirmed, answer, cx)
                }));
                if let Ok(Some(saves)) = start {
                    let results = futures::future::join_all(saves).await;
                    if results.into_iter().all(|result| result == Ok(true)) {
                        let _ = workbench.update(cx, |wb, cx| wb.in_close_group(group, |wb| {
                            wb.close_saved_tabs(&requested, cx);
                        }));
                    }
                }
            }
            let _ = sender.send(Ok(Value::Null));
        })
        .detach();
        Outcome::Pending(receiver)
    }

    /// Closing the last tab can remove the group. Only restore a different, still-open group.
    fn in_close_group<R: Default>(&mut self, group: u32, run: impl FnOnce(&mut Self) -> R) -> R {
        if self.editors.id == group {
            run(self)
        } else if self.editors.group(group).is_some() {
            self.with_group(group, run)
        } else {
            R::default()
        }
    }

    fn tab_version(&self, index: usize) -> u64 {
        let tab = self.editors.tab_model(index);
        let document = tab.document();
        if document.scheme == crate::notebook::NOTEBOOK_EDITOR_SCHEME {
            return self.host.notebooks.model(&document.path.to_string_lossy()).map_or(0, |model| model.version_id);
        }
        u64::from(tab.text_model().version_id)
    }

    fn confirm_close(&mut self, requested: &HashSet<u32>, confirmed: &HashMap<u32, u64>, answer: ConfirmResult, cx: &mut Context<Self>) -> Option<Vec<oneshot::Receiver<bool>>> {
        let mut indices = Vec::new();
        let mut dirty = Vec::new();
        for i in self.editors.group_indices_by_recency(self.editors.id) {
            let id = self.editors.editors[i].model_id;
            if !requested.contains(&id) {
                continue;
            }
            indices.push(i);
            if self.tab_is_dirty(i) && !self.tab_is_opened_in_other_group(i) {
                if confirmed.get(&id) != Some(&self.tab_version(i)) {
                    return None;
                }
                dirty.push(i);
            }
        }
        if answer == ConfirmResult::DontSave {
            self.discard_and_close(&dirty, &indices, cx);
            return None;
        }
        let tabs = dirty.into_iter().map(|i| (self.editors.id, i)).collect();
        Some(self.save_batch(tabs, Vec::new(), true, cx))
    }

    /// Save As can replace a draft. A new edit or an unrelated tab in the same slot must survive.
    fn close_saved_tabs(&mut self, requested: &HashSet<u32>, cx: &mut Context<Self>) {
        let indices: Vec<_> = self.editors.editors.iter().enumerate().filter_map(|(i, tab)| {
            (requested.contains(&tab.model_id) || tab.saved_from.is_some_and(|id| requested.contains(&id))).then_some(i)
        }).collect();
        if indices.iter().all(|&i| !self.tab_is_dirty(i) || self.tab_is_opened_in_other_group(i)) {
            self.discard_and_close(&[], &indices, cx);
        }
    }

    /// Reverts the editors at `indices` and closes the untitled ones, whose inputs a revert disposes (untitledTextEditorInput.ts).
    fn revert_and_close_untitled(&mut self, mut indices: Vec<usize>, cx: &mut Context<Self>) {
        indices.sort_unstable();
        let mut closed = false;
        for index in indices.into_iter().rev() {
            if self.revert_editor(index, cx) {
                self.editors.close(index);
                closed = true;
            }
        }
        if closed {
            self.editors_changed(cx);
        }
    }

    /// editorGroupView.ts `isOpenedInOtherGroup`: another group has a tab of the same document, a diff or merge
    /// editor only matching itself.
    fn tab_is_opened_in_other_group(&self, index: usize) -> bool {
        let compound = |editor: &crate::editor::OpenEditor| self.editors.diffs.contains_key(&editor.model_id) || self.editors.merges.contains_key(&editor.model_id);
        let editor = &self.editors.editors[index];
        let document = editor.document();
        !compound(editor) && self.editors.other_groups.iter().flat_map(|group| &group.editors).any(|other| !compound(other) && other.document().is(&document.scheme, &document.path))
    }

    /// The tab's working copy is dirty: its text model, or a notebook tab's notebook.
    fn tab_is_dirty(&self, index: usize) -> bool {
        let editor = self.editors.tab_model(index);
        match editor.document().scheme == crate::notebook::NOTEBOOK_EDITOR_SCHEME {
            true => {
                let key = editor.document().path.to_string_lossy().into_owned();
                self.host.notebooks.model(&key).is_some_and(|model| model.dirty) && !self.is_scratchpad_repl(&key)
            }
            false => editor.is_dirty(),
        }
    }

    /// Reverts `dirty` (ConfirmResult.DONT_SAVE), then closes the editors at `indices`.
    fn discard_and_close(&mut self, dirty: &[usize], indices: &[usize], cx: &mut Context<Self>) {
        for index in dirty {
            self.revert_editor(*index, cx);
        }
        let mut indices = indices.to_vec();
        indices.sort_unstable();
        for index in indices.into_iter().rev() {
            self.editors.close(index);
        }
        self.editors_changed(cx);
    }

    /// `editorService.revert` of one editor: a file's model reads its file again and is clean; an untitled model
    /// is emptied and answers true: its input is disposed (untitledTextEditorInput.ts), so the caller closes it.
    pub(super) fn revert_editor(&mut self, index: usize, cx: &mut Context<Self>) -> bool {
        let document = self.editors.tab_model(index).document();
        let (scheme, path) = (document.scheme.clone(), document.path.clone());
        drop(document);
        match scheme.as_str() {
            SEARCH_EDITOR_SCHEME => {
                self.revert_search_editor(index, cx);
                false
            }
            "untitled" => {
                self.revert_untitled(&path, cx);
                true
            }
            super::webview_panels::WEBVIEW_PANEL_SCHEME => {
                self.revert_custom_document(&path, cx);
                false
            }
            crate::notebook::NOTEBOOK_EDITOR_SCHEME => {
                self.revert_notebook(&path.to_string_lossy(), cx);
                false
            }
            _ => {
                if let Err(error) = self.revert_text_file(&scheme, &path, cx) {
                    self.notify_error(error);
                }
                false
            }
        }
    }
}

/// editorCommands.ts `mixinContext`: a list's open event (`{ editorOptions }`) passed after the command's arguments
/// gives the options the arguments leave out.
pub(super) fn mixin_open_context(context: Option<&Value>, options: Value) -> Value {
    let Some(Value::Object(context_options)) = context.map(|context| &context["editorOptions"]) else { return options };
    let mut merged = context_options.clone();
    if let Value::Object(options) = options {
        merged.extend(options);
    }
    Value::Object(merged)
}
/// The command's answer once every save is done; `answer` gets whether all of them succeeded.
pub(super) fn when_saved(saves: Vec<oneshot::Receiver<bool>>, answer: impl FnOnce(bool) -> Value + Send + 'static, cx: &mut Context<Workbench>) -> Outcome {
    let (sender, receiver) = oneshot::channel();
    cx.background_executor()
        .spawn(async move {
            let results = futures::future::join_all(saves).await;
            let _ = sender.send(Ok(answer(results.into_iter().all(|saved| saved == Ok(true)))));
        })
        .detach();
    Outcome::Pending(receiver)
}

/// `doShowSaveConfirm` and `getFileNamesMessage`.
pub(super) fn save_confirm_text(names: &[String]) -> (String, String) {
    let detail = crate::nls::ui("Your changes will be lost if you don't save them.");
    if let [name] = names {
        return (crate::nls::format_message("Do you want to save the changes you made to {0}?", &[name]), detail);
    }
    (crate::nls::format_message("Do you want to save the changes to the following {0} files?", &[&names.len().to_string()]), format!("{}\n{detail}", file_names_message(names)))
}

/// dialogs.ts `getFileNamesMessage`: up to ten names, then how many are not shown, each on a line.
pub(super) fn file_names_message(names: &[String]) -> String {
    let mut lines: Vec<String> = names.iter().take(MAX_CONFIRM_FILES).cloned().collect();
    match names.len().saturating_sub(MAX_CONFIRM_FILES) {
        0 => {}
        1 => lines.push(crate::nls::ui("...1 additional file not shown")),
        more => lines.push(crate::nls::format_message("...{0} additional files not shown", &[&more.to_string()])),
    }
    lines.push(String::new());
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::save_confirm_text;

    #[test]
    fn save_confirm_names_one_file_or_lists_up_to_ten() {
        assert_eq!(save_confirm_text(&["a.txt".into()]).0, "Do you want to save the changes you made to a.txt?");
        let names: Vec<String> = (0..12).map(|index| format!("{index}.txt")).collect();
        let (message, detail) = save_confirm_text(&names);
        assert_eq!(message, "Do you want to save the changes to the following 12 files?");
        assert!(detail.starts_with("0.txt\n1.txt\n"));
        assert!(detail.ends_with("9.txt\n...2 additional files not shown\n\nYour changes will be lost if you don't save them."));
    }
}
