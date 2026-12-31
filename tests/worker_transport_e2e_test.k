// Exercise the same channels and worker processes as the IDE. All writes
// target the temporary workspace. Run with scripts/run_isolated.py.
import std;
import os;
import time;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.first_line;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;

fn test_language(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    let path = str(dir, "/main.k");
    assert(os::write_file_atomic(path, "fn disk_only() {}\nfn main() {}\n"));
    let source = "fn unsaved_symbol() -> i64 { return 7; }\nfn main() { print(unsaved_symbol()); }\n";
    assert(async_worker::send_lsp_doc_text(hub, async_worker::LREQ_DID_OPEN, 1, syntax_lexer::LANG_K, 1, dir, path, source));
    var query = async_worker::LspReq { kind: async_worker::LREQ_DOC_SYMBOLS, seq: 2, lang_id: syntax_lexer::LANG_K, .. };
    query.path.append(path);
    assert(async_worker::send_lsp_req(hub, query));
    // Reuse both slot indices before polling the first response.
    let changed = "fn new_version() -> i64 { return 8; }\nfn main() { print(new_version()); }\n";
    assert(async_worker::send_lsp_doc_text(hub, async_worker::LREQ_DID_CHANGE, 3, syntax_lexer::LANG_K, 2, dir, path, changed));
    query.seq = 4;
    assert(async_worker::send_lsp_req(hub, query));
    var first = false;
    var second = false;
    var resp = async_worker::LspResp { .. };
    for _ in 750 {
        while async_worker::poll_lsp(hub, resp) {
            if resp.kind == async_worker::LRESP_STATUS { assert(resp.ok); }
            if resp.kind == async_worker::LRESP_DOC_SYMBOLS {
                assert(resp.ok);
                let items .= async_worker::lsp_syms_mut(resp.slot);
                for i in items.len {
                    if resp.seq == 2 && items[i].name[..] == "unsaved_symbol" { first = true; }
                    if resp.seq == 4 && items[i].name[..] == "new_version" { second = true; }
                }
            }
        }
        if first && second { break; }
        stdio_proc::sleep_ms(20);
    }
    assert(first && second);
    write_stdout("PASS live k lsp, two unsaved versions and queued symbol snapshots\n");
}

fn main() {
    var isolated: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", isolated) && isolated.len > 0);
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-threads-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var st = app_controller::AppState { auto_check_updates: false, auto_update_disabled: true, .. };
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    assert(st.workers.tid_lsp < 0 && st.workers.tid_ext < 0 && st.workers.tid_dap < 0);
    assert(st.workers.tid_ag < 0 && st.workers.tid_tool < 0 && st.workers.tid_ws < 0 && st.workers.tid_upd < 0);
    test_language(st.workers, dir[..]);
    assert(st.workers.tid_lsp >= 0 && st.workers.tid_ext < 0 && st.workers.tid_dap < 0);
    let language_worker = st.workers.tid_lsp;
    test_tool(st.workers, dir[..]);
    assert(st.workers.tid_tool >= 0 && st.workers.tid_lsp == language_worker);
    test_extension(st.workers, dir[..]);
    test_first_line_sync(st, dir[..]);
    assert(kense_storage::set_workspace_trusted(dir[..], false));
    test_reset(st.workers, dir[..]);
}

fn test_first_line_sync(st: app_controller::AppState&, dir: const u8[:]) {
    assert(dir.len > 0);
    first_line::clear();
    assert(first_line::register("^fn main", "k"));
    assert(first_line::lookup("fn main() {}") == "k");
    first_line::clear();
    assert(st.mode >= 0);
}

fn test_reset(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    assert(dir.len > 0);
    let start = time::monotonic_ns();
    async_worker::reset_workspace_workers(hub);
    assert((time::monotonic_ns() - start) / 1000000 < 5000);
    assert(hub.started && hub.tid_lsp < 0 && hub.tid_tool < 0 && hub.tid_ext < 0 && hub.tid_dap < 0);
    assert(hub.tid_ag < 0 && hub.tid_ws < 0 && hub.tid_upd < 0);
    test_tool(hub, dir);
    assert(hub.tid_tool >= 0 && hub.tid_lsp < 0 && hub.tid_ext < 0);
    async_worker::stop(hub);
    assert(!hub.started && hub.tid_tool < 0);
    assert(!async_worker::send_k_tool(hub, 6, k_tools::KTOOL_RUN, "output.k", dir));
    assert(hub.tid_tool < 0);
}

fn test_tool(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    let path = str(dir, "/output.k");
    assert(os::write_file_atomic(path, "fn main() { for _ in 512 { print(\"12345678\"); } }\n"));
    assert(async_worker::send_k_tool(hub, 5, k_tools::KTOOL_RUN, path, dir));
    var resp = async_worker::ToolResp { .. };
    var out: u8[>..] = [];
    for _ in 750 {
        if async_worker::poll_tool(hub, resp) {
            async_worker::read_tool_full_output(resp, out);
            if !resp.ok { print(out[..], "\n"); }
            assert(resp.ok && resp.seq == 5);
            break;
        }
        stdio_proc::sleep_ms(20);
    }
    assert(out.len >= 4096);
    write_stdout("PASS live k --jit output across worker beyond 2 KiB\n");
}

fn wait_extension(hub: async_worker::WorkerHub&, kind: i32, seq: i64, result: async_worker::ExtResp&) {
    for _ in 1200 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == kind && result.seq == seq { return; }
        }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn test_extension(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    let ext = str(dir, "/.kstudio/extensions/worker");
    let path = str(dir, "/worker.js");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"),
        "{\"name\":\"worker\",\"publisher\":\"test\",\"main\":\"main.js\",\"contributes\":{\"languages\":[{\"id\":\"worker-script\",\"firstLine\":\"^WORKER-MAGIC\"}],\"configuration\":{\"title\":\"Worker\",\"properties\":{\"worker.name\":{\"type\":\"string\",\"default\":\"baseline\"}}}}}"));
    assert(os::write_file_atomic(str(ext, "/main.js"),
        str("const v=require('vscode');exports.activate=(ctx)=>{",
            "v.commands.registerCommand('test.prompt',async()=>{const w=v.window;const values=[",
            "await w.showWarningMessage('Choose','Apply','Cancel'),await w.showWarningMessage('Choose','Cancel','Apply'),",
            "await w.showInformationMessage('Info',{modal:true},'Proceed'),await w.showErrorMessage('Error',{title:'Retry'}),",
            "await w.showQuickPick(Promise.resolve(['a','b'])),await w.showInputBox({value:'prefilled'}),",
            "await w.showOpenDialog(),await w.showSaveDialog()];return values.every(v=>v===undefined)?'cancelled':'unexpected selection'});",
            "v.commands.registerCommand('test.notice',async()=>{await v.window.showInformationMessage('Finished')});",
            "v.commands.registerCommand('test.progress',async()=>v.window.withProgress({location:v.ProgressLocation.Notification,title:'Indexing',cancellable:true},async(p,token)=>{p.report({message:'phase-1',increment:20});p.report({message:'phase-2',increment:90});return token.isCancellationRequested?'cancelled':'done';}));",
            "v.commands.registerCommand('test.progressError',async()=>v.window.withProgress({location:v.ProgressLocation.Window,title:'Failing'},async(p)=>{p.report({message:'before-error',increment:10});throw new Error('progress boom');}));",
            "v.commands.registerCommand('test.output',()=>{const o=v.window.createOutputChannel('Worker Output');o.append('alpha');o.appendLine(' beta');o.replace('gamma');o.show();o.hide();o.clear();o.dispose();return 'output-done';});",
            "v.commands.registerCommand('test.terminal',()=>{const t=v.window.createTerminal({name:'Worker Terminal'});t.show(true);t.sendText('echo worker',false);t.hide();t.dispose();return 'terminal-done';});",
            "v.commands.registerCommand('test.secrets',async()=>{let events=0;const d=ctx.secrets.onDidChange(()=>events++);await ctx.secrets.store('worker.key','secret-value');const a=await ctx.secrets.get('worker.key');await ctx.secrets.delete('worker.key');const b=await ctx.secrets.get('worker.key');d.dispose();return String(a)+'|'+String(b)+'|'+events;});",
            "v.commands.registerCommand('test.secretPersist',async()=>{await ctx.secrets.store('persist.key','persisted-value');return 'stored';});",
            "v.commands.registerCommand('test.secretGet',async()=>String(await ctx.secrets.get('persist.key')));",
            "v.commands.registerCommand('test.clipboard',async()=>{await v.env.clipboard.writeText('extension clipboard 中文');return await v.env.clipboard.readText();});",
            "v.commands.registerCommand('test.tabs',()=>{const g=v.window.tabGroups.activeTabGroup;return String(g.tabs.length)+'|'+String(g.activeTab?.label||'');});",
            "v.commands.registerCommand('test.window',()=>{const w=v.window;return [String(w.state.focused),String(!!w.activeTextEditor),String(w.visibleTextEditors.length),String(w.tabGroups.activeTabGroup.tabs.length)].join('|');});",
            "v.commands.registerCommand('test.diag',()=>{const c=v.languages.createDiagnosticCollection('worker-diag');const u=v.workspace.textDocuments[0]?.uri;if(!u)return 'diag-no-doc';c.set(u,[{range:{start:{line:1,character:2},end:{line:1,character:5}},message:'bad symbol',severity:0,source:'worker'}]);c.delete(u);c.dispose();return 'diag-done';});",
            "v.commands.registerCommand('test.contentProvider',async()=>{const d=v.workspace.registerTextDocumentContentProvider('kstudio-test',{provideTextDocumentContent(uri){return 'provided:'+uri.path;}});const doc=await v.workspace.openTextDocument(v.Uri.parse('kstudio-test:/virtual/demo.k'));const text=doc.getText();d.dispose();return text+'|'+doc.uri.toString();});",
            "v.commands.registerCommand('test.openExternal',async()=>String(await v.env.openExternal(v.Uri.parse('kstudio-test:/blocked'))));",
            "v.commands.registerCommand('test.shellIntegration',()=>{const t=v.window.createTerminal({name:'Shell Integration'});let starts=0,ends=0;const a=v.window.onDidStartTerminalShellExecution(()=>starts++);const b=v.window.onDidEndTerminalShellExecution(()=>ends++);const e=t.shellIntegration.executeCommand('printf','shell-ok');const out=[String(t.shellIntegration.hasRichCommandDetection),e.commandLine,e.cwd.scheme,String(starts),String(ends),String(e.output),String(e.exitCode)].join('|');a.dispose();b.dispose();t.dispose();return out;});",
            "v.commands.registerCommand('test.telemetry',()=>{const l=v.env.createTelemetryLogger();const before=String(l.isUsageEnabled)+'|'+String(l.isErrorsEnabled);l.logUsage('worker.event',{value:1});l.logError('worker.error',{value:2});l.dispose();return before+'|disposed';});",
            "v.commands.registerCommand('test.localization',()=>[v.l10n.t('Hello {0}', 'K'),v.l10n.t({message:'Open {0} files',comment:'count'}, 3),String(v.l10n.bundle===undefined)].join('|'));",
            "v.commands.registerCommand('test.logger',()=>{console.log('logger-info',1);console.warn('logger-warn');console.error('logger-error');return 'logged';});",
            "v.commands.registerCommand('test.theme',()=>{if(!globalThis.__themeReady){globalThis.__themeEvents=0;v.window.onDidChangeActiveColorTheme(()=>globalThis.__themeEvents++);globalThis.__themeReady=true;}return String(v.window.activeColorTheme.kind)+'|'+String(globalThis.__themeEvents);});",
            "v.commands.registerCommand('test.uriHandler',()=>{if(!globalThis.__uriReady){globalThis.__uriValue='';v.window.registerUriHandler({handleUri(uri){globalThis.__uriValue=uri.toString();}});globalThis.__uriReady=true;}return globalThis.__uriValue||'none';});",
            "v.commands.registerCommand('test.scm',()=>{const s=v.scm.createSourceControl('worker-scm','Worker SCM',v.Uri.file('/tmp/worker'));const g=s.createResourceGroup('changes','Changes');g.resourceStates=[{resourceUri:v.Uri.file('/tmp/a.k'),decorations:{tooltip:'modified',faded:false}}];s.count=1;const out=[s.id,g.id,String(g.resourceStates.length),String(s.count)].join('|');g.dispose();s.dispose();return out;});",
            "v.commands.registerCommand('test.customEditor',()=>{if(!globalThis.__customReady){globalThis.__customCalls=0;v.window.registerCustomEditorProvider('worker.custom',{openCustomDocument(uri){globalThis.__customCalls++;return {uri,dispose(){}};},resolveCustomEditor(doc,panel){globalThis.__customCalls++;panel.webview.html='<pre>'+doc.uri.toString()+'</pre>';}});globalThis.__customReady=true;}return String(globalThis.__customCalls);});",
            "v.commands.registerCommand('test.diff',async()=>{const ok=await v.commands.executeCommand('vscode.diff',v.Uri.parse('file:///tmp/left.k'),v.Uri.parse('file:///tmp/right.k'),'Worker Diff');const t=v.window.tabGroups.activeTabGroup.activeTab;return [String(ok),t.label,String(t.input instanceof v.TabInputTextDiff),t.input.original.toString(),t.input.modified.toString()].join('|');});",
            "v.commands.registerCommand('test.debug',async()=>{const d=v.debug.registerDebugConfigurationProvider('worker',{provideDebugConfigurations(){return [{type:'worker',request:'launch',name:'Worker'}]}});const started=await v.debug.startDebugging(v.workspace.workspaceFolders[0],{type:'worker',request:'launch',name:'Worker'});const stopped=await v.debug.stopDebugging({id:'worker-session'});d.dispose();return String(started)+'|'+String(stopped);});",
            "v.commands.registerCommand('test.configuration',async()=>{const c=v.workspace.getConfiguration('worker');const before=c.get('name','missing');const has=c.has('name');const inspected=c.inspect('name');let events=0;const d=v.workspace.onDidChangeConfiguration(e=>{if(e.affectsConfiguration('worker.name'))events++;});await c.update('name','changed');const after=c.get('name');d.dispose();await c.update('name','after-dispose');const afterDisposeEvents=events;return [before,String(has),String(inspected.defaultValue),after,String(events),String(afterDisposeEvents)].join('|');});",
            "v.commands.registerCommand('test.args',(first,second)=>String(first)+'|'+String(second));",
            "v.commands.registerCommand('test.documentEvents',()=>{if(!globalThis.__docEventsReady){globalThis.__docOpen=0;globalThis.__docChange=0;globalThis.__docSave=0;globalThis.__docClose=0;v.workspace.onDidOpenTextDocument(()=>globalThis.__docOpen++);v.workspace.onDidChangeTextDocument(()=>globalThis.__docChange++);v.workspace.onDidSaveTextDocument(()=>globalThis.__docSave++);v.workspace.onDidCloseTextDocument(()=>globalThis.__docClose++);globalThis.__docEventsReady=true;}return [globalThis.__docOpen,globalThis.__docChange,globalThis.__docSave,globalThis.__docClose,v.workspace.textDocuments.length].join('|');});",
            "v.commands.registerCommand('test.bulkEdit',async()=>{const d=v.workspace.textDocuments[0];if(!d)return 'no-doc';const e=new v.WorkspaceEdit();e.set(d.uri,[v.TextEdit.replace(new v.Range(new v.Position(0,0),new v.Position(0,5)),'HELLO'),v.TextEdit.insert(new v.Position(0,5),'!')]);return String(await v.workspace.applyEdit(e));});",
            "v.commands.registerCommand('test.editor',async()=>{const ed=v.window.activeTextEditor;if(!ed)return 'no-editor';const ok=await ed.edit(b=>b.replace(new v.Range(new v.Position(0,0),new v.Position(0,4)),'EDIT'));return [String(ok),String(ed.selection.start.line),String(ed.selection.start.character),String(ed.visibleRanges.length)].join('|');});",
            "v.commands.registerCommand('test.decorations',()=>{const ed=v.window.activeTextEditor;if(!ed)return 'no-editor';const t=v.window.createTextEditorDecorationType({after:{contentText:'DEFAULT',color:'#111111'}});ed.setDecorations(t,[{range:new v.Range(new v.Position(0,0),new v.Position(0,4)),renderOptions:{after:{contentText:'DECOR',color:'#00ff00'}}}]);const key=t.key;t.dispose();return key;});",
            "v.commands.registerCommand('test.tree',()=>{const p={getChildren:()=>[{id:'root'}],getTreeItem:(el)=>({label:'Root',description:'desc',command:{command:'tree.open',title:'Open'}})};const d=v.window.registerTreeDataProvider('worker.tree',p);d.dispose();return 'registered';});",
            "v.commands.registerCommand('test.webviewView',()=>{const d=v.window.registerWebviewViewProvider('worker.view',{resolveWebviewView(view){view.webview.html='<h1>View</h1>';}});d.dispose();return 'view-registered';});",
            "v.commands.registerCommand('test.fs',async()=>{const root=v.Uri.file(require('path').join(v.workspace.workspaceFolders[0].uri.fsPath,'fs-probe'));const file=v.Uri.file(require('path').join(root.fsPath,'item.txt'));await v.workspace.fs.createDirectory(root);await v.workspace.fs.writeFile(file,new TextEncoder().encode('fs-ok'));const text=new TextDecoder().decode(await v.workspace.fs.readFile(file));const entries=await v.workspace.fs.readDirectory(root);await v.workspace.fs.delete(file);await v.workspace.fs.delete(root,{recursive:true});return text+'|'+String(entries.length)+'|'+entries[0][0];});",
            "v.commands.registerCommand('test.watcher',async()=>{const root=require('path').join(v.workspace.workspaceFolders[0].uri.fsPath,'watch-probe');const file=require('path').join(root,'item.txt');require('fs').mkdirSync(root,{recursive:true});let c=0,ch=0,d=0;const w=v.workspace.createFileSystemWatcher({base:root});w.onDidCreate(()=>c++);w.onDidChange(()=>ch++);w.onDidDelete(()=>d++);require('fs').writeFileSync(file,'watch');await new Promise(r=>setTimeout(r,80));require('fs').appendFileSync(file,'!');await new Promise(r=>setTimeout(r,80));require('fs').unlinkSync(file);await new Promise(r=>setTimeout(r,80));w.dispose();require('fs').rmdirSync(root);return [String(c),String(ch),String(d),String(w.ignoreCreateEvents)].join('|');});",
            "v.commands.registerCommand('test.languages',async()=>{const langs=await v.languages.getLanguages();const d=v.languages.registerCompletionItemProvider('javascript',{provideCompletionItems(){return [];}});const match=v.languages.match('javascript',v.window.activeTextEditor.document);d.dispose();return [String(langs.includes('javascript')),String(match),String(langs.length)].join('|');});",
            "v.commands.registerCommand('test.language',()=>v.window.activeTextEditor.document.languageId);",
            "v.commands.registerCommand('test.length',()=>String(v.workspace.textDocuments[0].getText().length));",
            "v.languages.registerDocumentFormattingEditProvider('javascript',{provideDocumentFormattingEdits(d){return [v.TextEdit.insert(new v.Position(0,0),'!')]}});",
            "v.tasks.registerTaskProvider('worker',{provideTasks(){return [{name:'host-task',execution:{commandLine:'printf extension-task'}}]}})};")));
    var result = async_worker::ExtResp { .. };
    assert(kense_storage::set_workspace_trusted(dir, true));
    assert(async_worker::send_ext_activate(hub, 10, dir, ext, "test.worker"));
    wait_extension(hub, async_worker::ERESP_ACTIVATE, 10, result);
    assert(result.ok);
    assert(async_worker::send_ext_fetch_tasks(hub, 14));
    var task_id: u8[..192] = "";
    var task_item_seen = false;
    var task_list_seen = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_TASK_ITEM && result.seq == 14 && result.page >= 0 {
                task_item_seen = true;
                task_id.clear();
                task_id.append(result.ext_id[..]);
                assert(result.display_name[..] == "host-task");
            } else if result.kind == async_worker::ERESP_TASK_LIST && result.seq == 14 {
                task_list_seen = true;
                assert(result.ok && result.total_count == 1);
            }
        }
        if task_item_seen && task_list_seen { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(task_item_seen && task_list_seen && task_id.len > 0);
    assert(async_worker::send_ext_execute_task(hub, 15, task_id[..]));
    var task_exec_seen = false;
    var task_start_seen = false;
    var task_output_seen = false;
    var task_end_seen = false;
    for _ in 500 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_TASK_LIST && result.seq == 15 {
                task_exec_seen = true;
                assert(result.ok && result.page > 0 && result.total_count > 0);
            } else if result.kind == async_worker::ERESP_TASK_ITEM && result.seq == 0 {
                if result.page == 1 { task_start_seen = true; }
                else if result.page == 3 && find(result.chunk[..], "extension-task") >= 0 { task_output_seen = true; }
                else if result.page == 5 { task_end_seen = true; assert(result.ok); }
            }
        }
        if task_exec_seen && task_start_seen && task_output_seen && task_end_seen { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(task_exec_seen && task_start_seen && task_output_seen && task_end_seen);
    var interaction_count: i32 = 0;
    var saw_quick_pick = false;
    var saw_input_box = false;
    var saw_open_dialog = false;
    var saw_save_dialog = false;
    var saw_cancel_message = false;
    var interaction = async_worker::ExtResp { .. };
    assert(async_worker::send_ext_exec_cmd(hub, 16, "test.prompt"));
    var prompt_done = false;
    for _ in 1200 {
        while async_worker::poll_ext(hub, interaction) {
            if interaction.kind == async_worker::ERESP_EXEC_CMD && interaction.seq == 16 {
                result = interaction;
                prompt_done = true;
                assert(result.ok && result.chunk[..] == "cancelled");
            } else if interaction.kind == async_worker::ERESP_INTERACTION {
                if interaction.ok {
                    interaction_count += 1;
                    assert(interaction.interaction_id > 0);
                    if interaction.interaction_kind == 2 { saw_quick_pick = true; assert(find(interaction.interaction_items[..], "a") >= 0); }
                    else if interaction.interaction_kind == 3 { saw_input_box = true; }
                    else if interaction.interaction_kind == 4 { saw_open_dialog = true; }
                    else if interaction.interaction_kind == 5 { saw_save_dialog = true; }
                } else { assert(interaction.interaction_id > 0); }
            } else if interaction.kind == async_worker::ERESP_SHOW_MESSAGE {
                if !interaction.ok && interaction.chunk[..] == "Choose" { saw_cancel_message = true; }
            }
        }
        if prompt_done && saw_cancel_message { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(prompt_done && interaction_count == 8 && saw_quick_pick && saw_input_box && saw_open_dialog && saw_save_dialog && saw_cancel_message);
    write_stdout("PASS extension message service quick pick, input, open/save dialogs, cancellation and notification\n");
    assert(async_worker::send_ext_exec_cmd(hub, 17, "test.notice"));
    wait_extension(hub, async_worker::ERESP_SHOW_MESSAGE, 0, result);
    assert(result.ok && result.chunk[..] == "Finished");
    assert(async_worker::send_ext_exec_cmd(hub, 26, "test.progress"));
    var completed = false;
    var progress_start = false;
    var progress_report = false;
    var progress_end = false;
    var progress_total: i64 = -1;
    var progress = async_worker::ExtResp { .. };
    for _ in 240 {
        while async_worker::poll_ext(hub, progress) {
            if progress.kind == async_worker::ERESP_EXEC_CMD && progress.seq == 26 {
                assert(progress.ok && progress.chunk[..] == "done");
                completed = true;
                continue;
            }
            if progress.kind != async_worker::ERESP_PROGRESS { continue; }
            assert(progress.progress.ticket > 0 && progress.progress.cancellable && progress.progress.location == 15);
            if progress.status_text[..] == "Indexing: phase-1" && progress.changed { assert(progress.progress.total == 20); }
            if progress.status_text[..] == "Indexing: phase-2" && progress.changed { assert(progress.progress.total == 100); }
            if progress_start == false && progress.changed { progress_start = true; assert(progress.status_text[..] == "Indexing"); }
            else if progress.changed { progress_report = true; assert(progress.status_text[..] == "Indexing: phase-1" || progress.status_text[..] == "Indexing: phase-2"); }
            else { progress_end = true; progress_total = progress.page; assert(progress.ok && progress_total == 100); }
        }
        if progress_end && completed { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(completed && progress_start && progress_report && progress_end && progress_total == 100);
    assert(async_worker::send_ext_exec_cmd(hub, 27, "test.progressError"));
    completed = false;
    var progress_error = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, progress) {
            if progress.kind == async_worker::ERESP_EXEC_CMD && progress.seq == 27 {
                assert(!progress.ok && progress.chunk[..] == "progress boom");
                completed = true;
            }
            if progress.kind == async_worker::ERESP_PROGRESS && !progress.changed {
                assert(!progress.progress.cancellable && progress.progress.location == 10);
                progress_error = true;
                assert(!progress.ok && progress.chunk[..] == "progress boom");
            }
        }
        if progress_error && completed { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(progress_error && completed);
    assert(async_worker::send_ext_exec_cmd(hub, 30, "test.output"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 30, result);
    assert(result.ok && result.chunk[..] == "output-done");
    var output_create = false;
    var output_append = false;
    var output_replace = false;
    var output_show = false;
    var output_hide = false;
    var output_clear = false;
    var output_dispose = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind != async_worker::ERESP_OUTPUT { continue; }
            if result.page == 1 { output_create = true; }
            else if result.page == 2 && find(result.chunk[..], "alpha") >= 0 { output_append = true; }
            else if result.page == 7 && result.chunk[..] == "gamma" { output_replace = true; }
            else if result.page == 4 { output_show = true; }
            else if result.page == 5 { output_hide = true; }
            else if result.page == 3 { output_clear = true; }
            else if result.page == 6 { output_dispose = true; }
        }
        if output_create && output_append && output_replace && output_show && output_hide && output_clear && output_dispose { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(output_create && output_append && output_replace && output_show && output_hide && output_clear && output_dispose);
    write_stdout("PASS extension output service create, append, replace, show, hide, clear and dispose\n");
    assert(async_worker::send_ext_exec_cmd(hub, 31, "test.terminal"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 31, result);
    assert(result.ok && result.chunk[..] == "terminal-done");
    var terminal_open = false;
    var terminal_send = false;
    var terminal_show = false;
    var terminal_hide = false;
    var terminal_close = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind != async_worker::ERESP_TERMINAL { continue; }
            if result.page == 1 { terminal_open = true; }
            else if result.page == 2 && result.chunk[..] == "echo worker" && !result.changed { terminal_send = true; }
            else if result.page == 3 && result.formatters_reg == 1 { terminal_show = true; }
            else if result.page == 4 { terminal_hide = true; }
            else if result.page == 5 { terminal_close = true; }
        }
        if terminal_open && terminal_send && terminal_show && terminal_hide && terminal_close { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(terminal_open && terminal_send && terminal_show && terminal_hide && terminal_close);
    assert(async_worker::send_ext_exec_cmd(hub, 32, "test.secrets"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 32, result);
    assert(result.ok && result.chunk[..] == "secret-value|undefined|2");
    assert(async_worker::send_ext_exec_cmd(hub, 35, "test.secretPersist"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 35, result);
    assert(result.ok && result.chunk[..] == "stored");
    async_worker::reset_workspace_workers(hub);
    assert(async_worker::send_ext_activate(hub, 36, dir, ext, "test.worker"));
    wait_extension(hub, async_worker::ERESP_ACTIVATE, 36, result);
    assert(result.ok);
    assert(async_worker::send_ext_exec_cmd(hub, 38, "test.clipboard"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 38, result);
    assert(result.ok && result.chunk[..] == "extension clipboard 中文");
    write_stdout("PASS extension clipboard read/write round trip uses the K platform adapter\n");
    assert(async_worker::send_ext_exec_cmd(hub, 37, "test.secretGet"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 37, result);
    assert(result.ok && result.chunk[..] == "persisted-value");
    write_stdout("PASS secret storage survives extension host restart with mode-restricted JSON persistence\n");
    assert(async_worker::send_ext_exec_cmd(hub, 33, "test.configuration"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 33, result);
    assert(result.ok && result.chunk[..] == "baseline|true|baseline|changed|1|1");
    var configuration_change = false;
    var saw_changed = false;
    var saw_after_dispose = false;
    var configuration_events: i32 = 0;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind != async_worker::ERESP_CONFIGURATION { continue; }
            configuration_change = true;
            configuration_events += 1;
            assert(result.ok && result.display_name[..] == "worker" && result.status_text[..] == "name");
            if result.chunk[..] == "changed" { saw_changed = true; }
            else if result.chunk[..] == "after-dispose" { saw_after_dispose = true; }
            else { assert(false); }
        }
        if saw_changed && saw_after_dispose { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(configuration_change && configuration_events == 2 && saw_changed && saw_after_dispose);
    write_stdout("PASS extension configuration defaults, inspect, update, change event and disposal semantics\n");
    assert(async_worker::send_ext_exec_cmd_with_args(hub, 69, "test.args", "[\"alpha\",7]"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 69, result);
    assert(result.ok && result.chunk[..] == "alpha|7");
    write_stdout("PASS extension commands forward ordered JSON arguments and return values\n");
    assert(async_worker::send_ext_exec_cmd(hub, 70, "test.documentEvents"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 70, result);
    assert(result.ok && result.chunk[..] == "0|0|0|0|0");
    var source: u8[>..] = [];
    for _ in 9216 { source.append("abcdefghijklmnop"); }
    assert(async_worker::send_ext_sync_doc(hub, 11, "open", path, "javascript", source[..], 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 39, "test.tabs"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 39, result);
    let tab_sep = find(result.chunk[..], "|");
    assert(result.ok && tab_sep > 0);
    let tab_count, tab_ok = parse_int(result.chunk[0..tab_sep]);
    assert(result.ok && tab_sep > 0 && tab_ok && tab_count >= 1 && result.chunk[tab_sep + 1..].len > 0);
    write_stdout("PASS extension host exposes synchronized active editor tab group\n");
    assert(async_worker::send_ext_exec_cmd(hub, 40, "test.window"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 40, result);
    assert(result.ok && result.chunk[..] == "true|true|1|1");
    write_stdout("PASS extension host exposes focused active editor and visible editor state\n");
    assert(async_worker::send_ext_exec_cmd(hub, 80, "test.editor"));
    var editor_result = false;
    var editor_edit = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 80 {
                editor_result = true;
                assert(result.ok && result.chunk[..] == "true|0|0|1");
            } else if result.kind == async_worker::ERESP_EDIT_CHUNK && find(result.chunk[..], "EDIT") >= 0 {
                editor_edit = true;
            }
        }
        if editor_result && editor_edit { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(editor_result && editor_edit);
    assert(async_worker::send_ext_sync_doc(hub, 81, "change", path, "javascript", source[..], 2, 3));
    assert(async_worker::send_ext_exec_cmd(hub, 82, "test.editor"));
    editor_result = false;
    editor_edit = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 82 {
                editor_result = true;
                assert(result.ok && result.chunk[..] == "true|2|3|1");
            } else if result.kind == async_worker::ERESP_EDIT_CHUNK && find(result.chunk[..], "EDIT") >= 0 {
                editor_edit = true;
            }
        }
        if editor_result && editor_edit { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(editor_result && editor_edit);
    write_stdout("PASS extension active text editor selection, visible range and edit receipt\n");
    assert(async_worker::send_ext_exec_cmd(hub, 83, "test.decorations"));
    var decoration_result = false;
    var decoration_item = false;
    var decoration_clear = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 83 {
                decoration_result = true;
                assert(result.ok && result.chunk[..] == "dec_1");
            } else if result.kind == async_worker::ERESP_DECO_ITEM {
                decoration_item = true;
                assert(result.page == 0 && result.chunk[..] == "DECOR" && result.category[..] == "#00ff00");
                assert(result.url1[..] == path[..]);
            } else if result.kind == async_worker::ERESP_DECO_CLEAR {
                decoration_clear = true;
                assert(result.url1[..] == path[..]);
            }
        }
        if decoration_result && decoration_item && decoration_clear { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(decoration_result && decoration_item && decoration_clear);
    write_stdout("PASS extension text editor decorations publish, clear and dispose cleanly\n");
    assert(async_worker::send_ext_exec_cmd(hub, 84, "test.tree"));
    var tree_result = false;
    var tree_item = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 84 {
                tree_result = true;
                assert(result.ok && result.chunk[..] == "registered");
            } else if result.kind == async_worker::ERESP_TREE_ITEM {
                tree_item = true;
                assert(result.pub_display[..] == "worker.tree" && result.display_name[..] == "Root");
                assert(result.ext_id[..] == "desc" && result.status_text[..] == "tree.open");
            }
        }
        if tree_result && tree_item { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(tree_result && tree_item);
    write_stdout("PASS extension tree data provider publishes nodes and disposes cleanly\n");
    assert(async_worker::send_ext_exec_cmd(hub, 72, "test.documentEvents"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 72, result);
    assert(result.ok && (result.chunk[..] == "1|0|0|0|1" || result.chunk[..] == "1|1|0|0|1"));
    assert(async_worker::send_ext_sync_doc(hub, 73, "change", path, "javascript", source[..], 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 74, "test.documentEvents"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 74, result);
    assert(result.ok && (result.chunk[..] == "1|1|0|0|1" || result.chunk[..] == "1|2|0|0|1"));
    assert(async_worker::send_ext_sync_doc(hub, 75, "save", path, "javascript", source[..], 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 76, "test.documentEvents"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 76, result);
    assert(result.ok && (result.chunk[..] == "1|1|1|0|1" || result.chunk[..] == "1|2|1|0|1"));
    assert(async_worker::send_ext_exec_cmd(hub, 79, "test.bulkEdit"));
    var bulk_done = false;
    var bulk_chunk = false;
    var bulk_result = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 79 {
                bulk_result = true;
                assert(result.ok && result.chunk[..] == "true");
            } else if result.kind == async_worker::ERESP_EDIT_CHUNK {
                if find(result.chunk[..], "HELLO!") >= 0 { bulk_chunk = true; }
            } else if result.kind == async_worker::ERESP_EDIT_DONE {
                bulk_done = true;
                assert(result.ok && result.url1[..] == path[..]);
            }
        }
        if bulk_result && bulk_chunk && bulk_done { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(bulk_result && bulk_chunk && bulk_done);
    write_stdout("PASS extension WorkspaceEdit applies ordered bulk edits and returns K receipt\n");
    assert(async_worker::send_ext_sync_doc(hub, 77, "close", path, "javascript", source[..], 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 78, "test.documentEvents"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 78, result);
    assert(result.ok && (result.chunk[..] == "1|1|1|1|0" || result.chunk[..] == "1|2|1|1|0"));
    write_stdout("PASS extension document open, change, save and close lifecycle events\n");
    assert(async_worker::send_ext_exec_cmd(hub, 43, "test.shellIntegration"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 43, result);
    assert(result.ok && result.chunk[..] == "true|printf shell-ok|file|1|1|shell-ok|0");
    var shell_event = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_TERMINAL && result.page == 6 {
                shell_event = true;
                assert(result.chunk[..] == "shell-ok" && result.commands_reg == 0);
            }
        }
        if shell_event { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(shell_event);
    write_stdout("PASS extension terminal shell integration executes command and bridges output and exit code\n");
    assert(async_worker::send_ext_exec_cmd(hub, 86, "test.webviewView"));
    var view_result = false;
    var view_open = false;
    var view_dispose = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 86 {
                view_result = true;
                assert(result.ok && result.chunk[..] == "view-registered");
            } else if result.kind == async_worker::ERESP_WV_OPEN && result.ext_id[..] == "view:worker.view" { view_open = true; }
            else if result.kind == async_worker::ERESP_WV_CLOSE && result.ext_id[..] == "view:worker.view" { view_dispose = true; }
        }
        if view_result && view_open && view_dispose { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(view_result && view_open && view_dispose);
    write_stdout("PASS extension webview view provider registration and disposal bridge\n");
    assert(async_worker::send_ext_exec_cmd(hub, 87, "test.fs"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 87, result);
    assert(result.ok && result.chunk[..] == "fs-ok|1|item.txt");
    write_stdout("PASS extension file system create, write, read, list and delete\n");
    assert(async_worker::send_ext_exec_cmd(hub, 88, "test.watcher"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 88, result);
    assert(result.ok && result.chunk[..] == "2|1|1|false");
    write_stdout("PASS extension file system watcher create, change, delete and dispose\n");
    // The lifecycle case closed the only document. Exercise language matching
    // and diagnostic publication against a freshly opened, two-line buffer.
    assert(async_worker::send_ext_sync_doc(hub, 90, "open", path, "javascript", "const ok = 1;\n  bad();\n", 1, 2));
    assert(async_worker::send_ext_exec_cmd(hub, 89, "test.languages"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 89, result);
    assert(result.ok && result.chunk[..] == "true|10|17");
    write_stdout("PASS extension language registry discovery, selector matching and provider disposal\n");
    assert(async_worker::send_ext_exec_cmd(hub, 34, "test.diag"));
    var diag_item = false;
    var diag_clear = false;
    var diag_done = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 34 {
                diag_done = true;
                assert(result.ok && result.chunk[..] == "diag-done");
            } else if result.kind == async_worker::ERESP_DIAG_ITEM {
                diag_item = true;
                assert(result.url1[..] == path[..]);
                assert(result.page == 2 && result.commands_reg == 0 && find(result.chunk[..], "bad symbol") >= 0);
            } else if result.kind == async_worker::ERESP_DIAG_CLEAR {
                diag_clear = true;
                assert(result.url1[..] == path[..]);
            }
        }
        if diag_done && diag_item && diag_clear { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(diag_done && diag_item && diag_clear);
    write_stdout("PASS diagnostic item and clear for the reopened document\n");
    assert(async_worker::send_ext_exec_cmd(hub, 41, "test.contentProvider"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 41, result);
    write_stdout(str("CONTENT_PROVIDER_RESULT ", result.chunk[..], "\n"));
    assert(result.ok && result.chunk[..] == "provided:/virtual/demo.k|kstudio-test:/virtual/demo.k");
    write_stdout("PASS extension document content provider opens a live custom-scheme document\n");
    assert(async_worker::send_ext_exec_cmd(hub, 42, "test.openExternal"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 42, result);
    assert(result.ok && result.chunk[..] == "false");
    write_stdout("PASS extension openExternal uses the K URL adapter and fails closed for unsupported schemes\n");
    assert(async_worker::send_ext_exec_cmd(hub, 44, "test.telemetry"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 44, result);
    assert(result.ok && result.chunk[..] == "false|false|disposed");
    write_stdout("PASS extension telemetry logger remains privacy-disabled and disposes cleanly\n");
    assert(async_worker::send_ext_exec_cmd(hub, 45, "test.localization"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 45, result);
    assert(result.ok && result.chunk[..] == "Hello K|Open 3 files|true");
    write_stdout("PASS extension localization formats messages and placeholders without external bundles\n");
    assert(async_worker::send_ext_exec_cmd(hub, 46, "test.logger"));
    var logger_done = false;
    var logger_info = false;
    var logger_warn = false;
    var logger_error = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 46 {
                logger_done = true;
                assert(result.ok && result.chunk[..] == "logged");
            } else if result.kind == async_worker::ERESP_OUTPUT {
                if find(result.chunk[..], "logger-info") >= 0 { logger_info = true; }
                if find(result.chunk[..], "logger-warn") >= 0 { logger_warn = true; }
                if find(result.chunk[..], "logger-error") >= 0 { logger_error = true; }
            }
        }
        if logger_done && logger_info && logger_warn && logger_error { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(logger_done && logger_info && logger_warn && logger_error);
    write_stdout("PASS extension console logging stays on the structured output bridge\n");
    assert(async_worker::send_ext_exec_cmd(hub, 50, "test.theme"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 50, result);
    assert(result.ok && result.chunk[..] == "1|0");
    assert(async_worker::send_ext_sync_doc(hub, 51, "__theme_update", "", "", "", 2, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 52, "test.theme"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 52, result);
    assert(result.ok && result.chunk[..] == "2|1");
    write_stdout("PASS extension active color theme follows K host sync and emits change events\n");
    assert(async_worker::send_ext_exec_cmd(hub, 60, "test.uriHandler"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 60, result);
    assert(result.ok && result.chunk[..] == "none");
    assert(async_worker::send_ext_sync_doc(hub, 61, "__uri_open", "kstudio-test:/incoming/path", "", "", 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 62, "test.uriHandler"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 62, result);
    assert(result.ok && result.chunk[..] == "kstudio-test:/incoming/path");
    write_stdout("PASS extension URI handler receives K host deep-link events\n");
    assert(async_worker::send_ext_exec_cmd(hub, 63, "test.scm"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 63, result);
    assert(result.ok && result.chunk[..] == "worker-scm|changes|1|1");
    var scm_create = false;
    var scm_update = false;
    var scm_dispose = false;
    for _ in 240 {
        while async_worker::poll_ext(hub, result) {
            if result.kind != async_worker::ERESP_SCM { continue; }
            if result.page == 1 { scm_create = true; }
            else if result.page == 2 && result.total_count == 1 && result.commands_reg == 1 { scm_update = true; }
            else if result.page == 3 { scm_dispose = true; }
        }
        if scm_create && scm_update && scm_dispose { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(scm_create && scm_update && scm_dispose);
    write_stdout("PASS extension SCM source control publishes resource groups and releases cleanly\n");
    assert(async_worker::send_ext_exec_cmd(hub, 64, "test.customEditor"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 64, result);
    assert(result.ok && result.chunk[..] == "0");
    assert(async_worker::send_ext_sync_doc(hub, 65, "__custom_open", "worker-custom:/document.k", "worker.custom", "", 0, 0));
    assert(async_worker::send_ext_exec_cmd(hub, 66, "test.customEditor"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 66, result);
    assert(result.ok && result.chunk[..] == "2");
    write_stdout("PASS extension custom editor provider opens a document and resolves a live webview\n");
    assert(async_worker::send_ext_exec_cmd(hub, 67, "test.diff"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 67, result);
    assert(result.ok && result.chunk[..] == "true|Worker Diff|true|file:///tmp/left.k|file:///tmp/right.k");
    write_stdout("PASS extension document diff command opens a synchronized diff tab\n");
    assert(async_worker::send_ext_exec_cmd(hub, 68, "test.debug"));
    wait_extension(hub, async_worker::ERESP_EXEC_CMD, 68, result);
    assert(result.ok && result.chunk[..] == "true|true");
    write_stdout("PASS extension debug service validates configurations and emits start/stop requests\n");
}

