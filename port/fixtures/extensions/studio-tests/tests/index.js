const assert = require('node:assert/strict');
const vscode = require('vscode');

exports.run = async () => {
    const mode=process.env.STUDIO_CHECK_MODE;
    assert.equal(vscode.workspace.workspaceFolders?.length||0,mode==='empty'?0:1);
    assert.equal(vscode.workspace.isTrusted,mode!=='restricted');
    assert.equal(vscode.extensions.getExtension('kense.studio'),undefined);
    for (const id of ['kense-labs.idea-keymap', 'kstudio.kotlin']) {
        assert.equal(Boolean(vscode.extensions.getExtension(id)), mode !== 'disabled', id);
    }
    assert.ok(vscode.extensions.getExtension('kense-labs.klang-language'), 'unrelated built-in K extension');
    const commands=await vscode.commands.getCommands();
    for(const id of ['kstudio.newChat','workbench.view.extension.kstudio-tasks','kstudio.tasks.focus'])
        assert.ok(!commands.includes(id),id);
    assert.ok(!vscode.window.tabGroups.all.some(group=>group.tabs.some(tab=>tab.input?.viewType?.endsWith('kstudio.chat'))));
    if (mode === 'project') await checkEditorNavigation();
    console.log('ok standard workbench startup',mode);
};


async function checkEditorNavigation() {
    const folder = vscode.workspace.workspaceFolders[0];
    // The welcome tab occupies the first slot on a fresh profile.
    const startupTabs = vscode.window.tabGroups.activeTabGroup.tabs;
    if (startupTabs.length) assert.ok(await vscode.window.tabGroups.close(startupTabs));
    const documents = [];
    for (const name of ['one.txt', 'two.txt', 'three.txt']) {
        const uri = vscode.Uri.joinPath(folder.uri, name);
        await vscode.workspace.fs.writeFile(uri, Buffer.from(name));
        const doc = await vscode.workspace.openTextDocument(uri);
        await vscode.window.showTextDocument(doc, { preview: false });
        documents.push(doc);
    }

    async function navigate(command, expected, ...args) {
        await vscode.commands.executeCommand('workbench.action.' + command, ...args);
        // Editor and tab updates travel over separate host notifications.
        const deadline = Date.now() + 3000;
        const active = () => vscode.window.activeTextEditor?.document;
        const tab = () => vscode.window.tabGroups.activeTabGroup.activeTab?.input?.uri?.toString();
        const uri = documents[expected].uri.toString();
        while ((active() !== documents[expected] || tab() !== uri) && Date.now() < deadline) {
            await new Promise(resolve => setTimeout(resolve, 20));
        }
        assert.equal(active()?.uri.toString(), uri, command + ' active editor');
        assert.equal(tab(), uri, command + ' active tab');
    }
    await navigate('previousEditor', 1);
    await navigate('nextEditor', 2);
    await navigate('firstEditorInGroup', 0);
    await navigate('previousEditorInGroup', 2);
    await navigate('nextEditorInGroup', 0);
    await navigate('lastEditorInGroup', 2);
    await navigate('openEditorAtIndex', 1, 1);
    await navigate('openEditorAtIndex1', 0);
    await navigate('openEditorAtIndex9', 0);
}
