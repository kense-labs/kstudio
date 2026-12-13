const assert = require('node:assert/strict');
const vscode = require('vscode');

exports.run = async () => {
    assert.equal(vscode.workspace.getConfiguration('editor').get('fontFamily'),"'Fira Code', monospace");
    const idea = vscode.extensions.getExtension('kense-labs.idea-keymap');
    assert.ok(idea, 'missing default IDEA keymap');
    const available = new Set(await vscode.commands.getCommands(true));
    // K commands are contributed before their extension activates on the first K file.
    for (const entry of vscode.extensions.getExtension('kense-labs.klang-language').packageJSON.contributes.commands) {
        available.add(entry.command);
    }
    const missing = idea.packageJSON.contributes.keybindings.filter(rule => !available.has(rule.command));
    assert.deepEqual(missing.map(rule => rule.command), [], 'unregistered IDEA commands');
    const theme=vscode.extensions.getExtension('kense-labs.material-icon-theme');
    assert.ok(theme,'missing offline Material icons');
    assert.equal(vscode.workspace.getConfiguration('workbench').get('iconTheme'),'material-icon-theme');
    const path=require('node:path'),fs=require('node:fs');
    const file=path.resolve(theme.extensionPath,theme.packageJSON.contributes.iconThemes[0].path);
    const icons=JSON.parse(fs.readFileSync(file,'utf8'));
    const entries=Object.entries(icons.iconDefinitions);
    assert.equal(entries.length,1263);
    for(const [id,def] of entries) assert.ok(fs.existsSync(path.resolve(path.dirname(file),def.iconPath)),id);
    assert.equal(icons.fileExtensions.k,'klang');
    assert.equal(icons.light.fileExtensions.k,'klang-light');
    assert.ok(fs.existsSync(path.join(theme.extensionPath,'NOTICE.txt')));
    const actual = vscode.env.language;
    if (process.env.EXPECT_LANGUAGE) assert.equal(actual, process.env.EXPECT_LANGUAGE);
    const k = vscode.extensions.getExtension('kense-labs.klang-language');
    assert.ok(k, 'missing K support');
    const suffix = actual === 'en' ? '' : '.' + actual;
    const messages = JSON.parse(fs.readFileSync(path.join(k.extensionPath, 'package.nls' + suffix + '.json'), 'utf8'));
    const { commands, debuggers } = k.packageJSON.contributes;
    assert.equal(commands.length, 6);
    for (const command of commands) {
        const key = 'command.' + command.command.split('.')[1];
        assert.equal(command.title, messages[key], actual + ' ' + command.command);
    }
    assert.deepEqual(debuggers[0].configurationSnippets.map(s => s.label), [messages.debug, messages.run]);
    const packs = vscode.extensions.all.filter(e => e.id.toLowerCase().startsWith('ms-ceintl.vscode-language-pack-'));
    assert.equal(packs.length, 13);
    const languages = await vscode.languages.getLanguages();
    for (const id of ['klang','kcl','zig','kotlin','elixir','eex','html-eex','javascript','typescript','python','rust','go','java','cpp','ruby','swift','sql']) {
        assert.ok(languages.includes(id), id);
    }
    for (const [file, language] of Object.entries({ 'main.k':'klang', 'k.kcl':'kcl', 'main.kt':'kotlin', 'main.zig':'zig', 'mix.exs':'elixir', 'page.eex':'eex' })) {
        const doc = await vscode.workspace.openTextDocument(vscode.Uri.joinPath(vscode.workspace.workspaceFolders[0].uri, file));
        assert.equal(doc.languageId, language, file);
    }
    console.log('ok language ' + actual + ', 13 offline packs, ' + languages.length + ' language IDs, file detection and 1263 Material theme definitions');
};
