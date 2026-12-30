// The tests that run inside VS Code. They use the editor's own commands, so what is checked is what a user
// gets: the extension starts the server, and the providers answer through the language client.

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vscode = require('vscode');

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Polls until `fn` returns something truthy. */
async function until(what, fn, timeout = 20000) {
    const start = Date.now();
    for (;;) {
        const res = await fn();
        if (res) return res;
        if (Date.now() - start > timeout) throw new Error(`Timed out waiting for ${what}.`);
        await sleep(100);
    }
}

function positionOf(doc, needle, delta = 0) {
    const offset = doc.getText().indexOf(needle);
    assert.ok(offset >= 0, `"${needle}" is in the document`);
    return doc.positionAt(offset + delta);
}

function hoverText(hovers) {
    return hovers.map((h) => h.contents.map((c) => (typeof c === 'string' ? c : c.value)).join('\n')).join('\n');
}

async function edit(doc, text) {
    const all = new vscode.Range(doc.positionAt(0), doc.positionAt(doc.getText().length));
    const e = new vscode.WorkspaceEdit();
    e.replace(doc.uri, all, text);
    assert.ok(await vscode.workspace.applyEdit(e));
}

const tests = [];
const test = (name, fn) => tests.push({ name, fn });

let doc;
let original;

test('The extension activates on a Cyber file and the server publishes diagnostics', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    doc = await vscode.workspace.openTextDocument(path.join(folder, 'main.cy'));
    assert.strictEqual(doc.languageId, 'cyber');
    await vscode.window.showTextDocument(doc);
    original = doc.getText();

    // No error yet. An edit adds two, in different bodies.
    await edit(doc, original.replace('return total', 'return total + nope1') + 'print(nope2)\n');
    const diags = await until('diagnostics', () => {
        const d = vscode.languages.getDiagnostics(doc.uri);
        return d.length >= 2 ? d : null;
    });
    const messages = diags.map((d) => d.message).sort();
    assert.deepStrictEqual(messages, ['Undeclared variable `nope1`.', 'Undeclared variable `nope2`.']);
    assert.ok(diags.every((d) => d.source === 'cyber' && d.severity === vscode.DiagnosticSeverity.Error));
    const first = diags.find((d) => d.message.includes('nope1'));
    assert.strictEqual(doc.getText(first.range), 'nope1');

    // Fixed again: the diagnostics go away.
    await edit(doc, original);
    await until('no diagnostics', () => vscode.languages.getDiagnostics(doc.uri).length === 0);
});

test('Hover', async () => {
    let hovers = await vscode.commands.executeCommand('vscode.executeHoverProvider', doc.uri, positionOf(doc, 'add(1', 1));
    assert.ok(hoverText(hovers).includes('fn add(first int, second int) -> int'), hoverText(hovers));
    hovers = await vscode.commands.executeCommand('vscode.executeHoverProvider', doc.uri, positionOf(doc, 'n := add'));
    assert.ok(hoverText(hovers).includes('n int'), hoverText(hovers));
});

test('Go to definition, in the document and in a module', async () => {
    let defs = await vscode.commands.executeCommand('vscode.executeDefinitionProvider', doc.uri, positionOf(doc, 'add(1', 1));
    assert.strictEqual(defs.length, 1);
    assert.strictEqual((defs[0].uri || defs[0].targetUri).fsPath, doc.uri.fsPath);
    assert.strictEqual((defs[0].range || defs[0].targetRange).start.line, positionOf(doc, 'fn add').line);

    defs = await vscode.commands.executeCommand('vscode.executeDefinitionProvider', doc.uri, positionOf(doc, 'twice', 1));
    assert.strictEqual(defs.length, 1);
    assert.strictEqual(path.basename((defs[0].uri || defs[0].targetUri).fsPath), 'lib.cy');
});

test('References and highlights', async () => {
    const refs = await vscode.commands.executeCommand('vscode.executeReferenceProvider', doc.uri, positionOf(doc, 'total :='));
    assert.strictEqual(refs.length, 2);
    const marks = await vscode.commands.executeCommand('vscode.executeDocumentHighlights', doc.uri, positionOf(doc, 'first +'));
    assert.strictEqual(marks.length, 2);
});

test('References across files and workspace symbols', async () => {
    // `lib.cy` is not open. The use here and the declaration there are both found.
    const refs = await vscode.commands.executeCommand('vscode.executeReferenceProvider', doc.uri, positionOf(doc, 'twice', 1));
    const files = refs.map((r) => path.basename(r.uri.fsPath)).sort();
    assert.deepStrictEqual(files, ['lib.cy', 'main.cy']);

    const syms = await vscode.commands.executeCommand('vscode.executeWorkspaceSymbolProvider', 'twi');
    assert.ok(syms.some((s) => s.name === 'twice' && path.basename(s.location.uri.fsPath) === 'lib.cy'), JSON.stringify(syms.map((s) => s.name)));
    const all = await vscode.commands.executeCommand('vscode.executeWorkspaceSymbolProvider', 'scale');
    assert.ok(all.some((s) => s.name === 'Vec2.scale'));
});

test('Semantic tokens', async () => {
    const legend = await vscode.commands.executeCommand('vscode.provideDocumentSemanticTokensLegend', doc.uri);
    assert.ok(legend.tokenTypes.includes('method') && legend.tokenTypes.includes('namespace'));
    const tokens = await vscode.commands.executeCommand('vscode.provideDocumentSemanticTokens', doc.uri);
    assert.ok(tokens.data.length >= 5 * 10, `tokens: ${tokens.data.length / 5}`);
    // Decode to (line, char, type name) and look for the method call and the module name.
    const found = [];
    let line = 0;
    let char = 0;
    for (let i = 0; i < tokens.data.length; i += 5) {
        if (tokens.data[i] !== 0) char = 0;
        line += tokens.data[i];
        char += tokens.data[i + 1];
        const text = doc.getText(new vscode.Range(line, char, line, char + tokens.data[i + 2]));
        found.push(`${text}:${legend.tokenTypes[tokens.data[i + 3]]}`);
    }
    for (const want of ['scale:method', 'lib:namespace', 'twice:function', 'Vec2:type', 'x:property', 'n:variable']) {
        assert.ok(found.includes(want), `${want} in ${found}`);
    }
});

test('Rename of a local, of a function across files, and no rename in a standard module', async () => {
    const edits = await vscode.commands.executeCommand('vscode.executeDocumentRenameProvider', doc.uri, positionOf(doc, 'total :='), 'sum_');
    const changes = edits.entries();
    assert.strictEqual(changes.length, 1);
    assert.strictEqual(changes[0][1].length, 2);
    assert.ok(changes[0][1].every((e) => e.newText === 'sum_'));

    // `lib.twice`: the call here and the declaration in `lib.cy`, which is not open.
    const fn = await vscode.commands.executeCommand('vscode.executeDocumentRenameProvider', doc.uri, positionOf(doc, 'twice', 1), 'double');
    const files = fn.entries().map(([uri, list]) => `${path.basename(uri.fsPath)}:${list.length}`).sort();
    assert.deepStrictEqual(files, ['lib.cy:1', 'main.cy:1']);
    const here = fn.get(doc.uri)[0];
    assert.strictEqual(doc.getText(here.range), 'twice');

    // The editor asks whether the place can be renamed first, and the server says why not.
    await assert.rejects(
        () => vscode.commands.executeCommand('vscode.executeDocumentRenameProvider', doc.uri, positionOf(doc, 'print(lib', 1), 'show'),
        /standard module `core`/
    );
});

test('Outline and folding', async () => {
    const syms = await vscode.commands.executeCommand('vscode.executeDocumentSymbolProvider', doc.uri);
    const names = syms.map((s) => s.name);
    for (const name of ['Vec2', 'Vec2.scale', 'add', 'v', 'n']) {
        assert.ok(names.includes(name), `${name} in ${names}`);
    }
    assert.deepStrictEqual(syms.find((s) => s.name === 'Vec2').children.map((s) => s.name), ['x', 'y']);
    const folds = await vscode.commands.executeCommand('vscode.executeFoldingRangeProvider', doc.uri);
    assert.ok(folds.some((f) => f.start === positionOf(doc, 'type Vec2').line));
});

test('Completion and signature help while typing', async () => {
    // The document does not parse while the line ends in the `.` or in the open bracket.
    await edit(doc, original + 'w := v.');
    let end = doc.positionAt(doc.getText().length);
    let list = await vscode.commands.executeCommand('vscode.executeCompletionItemProvider', doc.uri, end, '.');
    let labels = list.items.map((i) => (typeof i.label === 'string' ? i.label : i.label.label));
    assert.ok(labels.includes('x') && labels.includes('y') && labels.includes('scale'), String(labels));
    const scale = list.items.find((i) => (i.label.label || i.label) === 'scale');
    assert.strictEqual(scale.detail, 'fn (&Vec2) scale(by float) -> float');
    assert.strictEqual(scale.kind, vscode.CompletionItemKind.Method);

    await edit(doc, original + 'w := ');
    end = doc.positionAt(doc.getText().length);
    list = await vscode.commands.executeCommand('vscode.executeCompletionItemProvider', doc.uri, end);
    labels = list.items.map((i) => (typeof i.label === 'string' ? i.label : i.label.label));
    for (const name of ['v', 'n', 'add', 'Vec2', 'lib', 'print']) {
        assert.ok(labels.includes(name), `${name} is offered`);
    }

    await edit(doc, original + 'w := add(1, ');
    end = doc.positionAt(doc.getText().length);
    const help = await vscode.commands.executeCommand('vscode.executeSignatureHelpProvider', doc.uri, end, ',');
    assert.strictEqual(help.signatures[0].label, 'fn add(first int, second int) -> int');
    assert.strictEqual(help.signatures[0].parameters.length, 2);
    assert.strictEqual(help.activeParameter, 1);

    await edit(doc, original);
});

test('Format Document', async () => {
    await edit(doc, original.replace('fn add(first int, second int) -> int:', 'fn add(first int,second int)->int:'));
    const edits = await vscode.commands.executeCommand('vscode.executeFormatDocumentProvider', doc.uri, { tabSize: 4, insertSpaces: true });
    // The server sends one edit for the whole document and the editor reduces it to the parts that differ.
    assert.ok(edits.length >= 1);
    const e = new vscode.WorkspaceEdit();
    e.set(doc.uri, edits);
    assert.ok(await vscode.workspace.applyEdit(e));
    assert.strictEqual(doc.getText(), original);
});

test('Format Selection changes the selected lines only', async () => {
    const messy = original
        .replace('fn add(first int, second int) -> int:', 'fn add(first int,second int)->int:')
        .replace('n := add(1, 2)', 'n := add(1,2)');
    await edit(doc, messy);
    const line = positionOf(doc, 'n := add').line;
    const range = new vscode.Range(line, 0, line + 1, 0);
    const edits = await vscode.commands.executeCommand('vscode.executeFormatRangeProvider', doc.uri, range, { tabSize: 4, insertSpaces: true });
    const e = new vscode.WorkspaceEdit();
    e.set(doc.uri, edits);
    assert.ok(await vscode.workspace.applyEdit(e));
    assert.strictEqual(doc.getText(), messy.replace('n := add(1,2)', 'n := add(1, 2)'));
    await edit(doc, original);
});

test('Call hierarchy: callers across files and callees', async () => {
    const items = await vscode.commands.executeCommand('vscode.prepareCallHierarchy', doc.uri, positionOf(doc, 'twice', 1));
    assert.strictEqual(items.length, 1);
    assert.strictEqual(items[0].name, 'twice');
    assert.strictEqual(path.basename(items[0].uri.fsPath), 'lib.cy');
    const incoming = await vscode.commands.executeCommand('vscode.provideIncomingCalls', items[0]);
    assert.deepStrictEqual(incoming.map((c) => c.from.name), ['main.cy']);

    const add = await vscode.commands.executeCommand('vscode.prepareCallHierarchy', doc.uri, positionOf(doc, 'add(1', 1));
    const callers = await vscode.commands.executeCommand('vscode.provideIncomingCalls', add[0]);
    assert.strictEqual(callers[0].fromRanges.length, 1);
    // The top level of `main.cy` calls `add`, `lib.twice` and `Vec2.scale`. `print` is in a standard module.
    const outgoing = await vscode.commands.executeCommand('vscode.provideOutgoingCalls', callers[0].from);
    assert.deepStrictEqual(outgoing.map((c) => c.to.name).sort(), ['Vec2.scale', 'add', 'twice']);
});

let hdoc;

test('Lint diagnostics: an unused module, an unused local and a scope exit', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    hdoc = await vscode.workspace.openTextDocument(path.join(folder, 'hints.cy'));
    await vscode.window.showTextDocument(hdoc);
    const diags = await until('lint diagnostics', () => {
        const d = vscode.languages.getDiagnostics(hdoc.uri);
        return d.length >= 3 ? d : null;
    });
    const byCode = (code) => diags.find((d) => (d.code && d.code.value !== undefined ? d.code.value : d.code) === code);

    const use = byCode('unused-use');
    assert.strictEqual(use.message, 'The module `math` is never used.');
    assert.strictEqual(use.severity, vscode.DiagnosticSeverity.Warning);
    assert.deepStrictEqual(use.tags, [vscode.DiagnosticTag.Unnecessary]);

    const local = byCode('unused-local');
    assert.strictEqual(local.message, '`spare` is never used. Prefix it with `_` to keep it.');
    assert.strictEqual(hdoc.getText(local.range), 'spare');

    const exit = byCode('scope-exit');
    assert.strictEqual(exit.severity, vscode.DiagnosticSeverity.Information);
    assert.strictEqual(hdoc.getText(exit.range), 'return');
    assert.strictEqual(exit.range.start.line, positionOf(hdoc, 'return 1').line);
});

test('Quick fixes for the lint diagnostics and for a compile error', async () => {
    const fixesAt = async (needle) => {
        const at = positionOf(hdoc, needle);
        const actions = await vscode.commands.executeCommand('vscode.executeCodeActionProvider', hdoc.uri, new vscode.Range(at, at));
        return actions.filter((a) => a.kind && a.kind.value === 'quickfix');
    };
    let fixes = await fixesAt('spare');
    assert.deepStrictEqual(fixes.map((a) => a.title), ['Prefix `spare` with `_`']);
    let edits = fixes[0].edit.get(hdoc.uri);
    assert.strictEqual(edits[0].newText, '_');
    assert.deepStrictEqual(edits[0].range.start, positionOf(hdoc, 'spare'));

    fixes = await fixesAt('use math');
    assert.deepStrictEqual(fixes.map((a) => a.title), ['Remove `use math`']);
    edits = fixes[0].edit.get(hdoc.uri);
    assert.strictEqual(edits[0].newText, '');
    assert.strictEqual(edits[0].range.start.line, 0);
    assert.strictEqual(edits[0].range.end.line, 1);

    // The compiler sends the fix with the error, and the editor applies it as it is.
    const original = hdoc.getText();
    await edit(hdoc, 'use math\nprint(math.isNaN(1.0))\n');
    await until('the compile error', () => vscode.languages.getDiagnostics(hdoc.uri).some((d) => d.severity === vscode.DiagnosticSeverity.Error));
    fixes = await fixesAt('isNaN');
    assert.deepStrictEqual(fixes.map((a) => a.title), ['Change to `is_nan`']);
    assert.ok(await vscode.workspace.applyEdit(fixes[0].edit));
    assert.strictEqual(hdoc.getText(), 'use math\nprint(math.is_nan(1.0))\n');
    await until('no errors after the fix', () => !vscode.languages.getDiagnostics(hdoc.uri).some((d) => d.severity === vscode.DiagnosticSeverity.Error));

    await edit(hdoc, original);
    await until('the lint diagnostics again', () => vscode.languages.getDiagnostics(hdoc.uri).length >= 3);
});

test('Inlay hints: inferred types, the statement that waits for fibers and parameter names', async () => {
    const all = new vscode.Range(0, 0, hdoc.lineCount, 0);
    const hints = await vscode.commands.executeCommand('vscode.executeInlayHintProvider', hdoc.uri, all);
    const label = (h) => (typeof h.label === 'string' ? h.label : h.label.map((p) => p.value).join(''));
    const at = (needle, delta) => hints.find((h) => h.position.isEqual(positionOf(hdoc, needle, delta)));

    const spare = at('spare', 'spare'.length);
    assert.ok(spare, JSON.stringify(hints.map(label)));
    assert.strictEqual(label(spare).trim(), 'int');
    assert.strictEqual(spare.kind, vscode.InlayHintKind.Type);
    assert.ok(at('total :=', 'total'.length));

    const waits = hints.find((h) => label(h).includes('waits for fibers'));
    assert.ok(waits, JSON.stringify(hints.map(label)));
    assert.deepStrictEqual(waits.position, positionOf(hdoc, 'return 1', 'return 1'.length));

    // The parameter names before the arguments of `s.start(step, {1})`.
    const func = at('step, {1}', 0);
    assert.ok(func, JSON.stringify(hints.map(label)));
    assert.strictEqual(label(func), 'func:');
    assert.strictEqual(func.kind, vscode.InlayHintKind.Parameter);
    assert.strictEqual(label(at('{1})', 0)), 'args:');
});

test('Hover shows the doc comment of the declaration', async () => {
    const hovers = await vscode.commands.executeCommand('vscode.executeHoverProvider', hdoc.uri, positionOf(hdoc, 'halve(4', 1));
    const text = hoverText(hovers);
    assert.ok(text.includes('fn halve(n int) -> int'), text);
    assert.ok(text.includes('Halves a number.'), text);
});

test('Every syntax error gets a diagnostic', async () => {
    const original = hdoc.getText();
    await edit(hdoc, 'fn a():\n    x := )\n\nfn b():\n    y := ]\n\nprint(1 +)\n');
    const diags = await until('three syntax errors', () => {
        const d = vscode.languages.getDiagnostics(hdoc.uri).filter((x) => x.severity === vscode.DiagnosticSeverity.Error);
        return d.length >= 3 ? d : null;
    });
    assert.deepStrictEqual(diags.map((d) => d.range.start.line).sort(), [1, 4, 6]);
    // The outline keeps the declarations that parse.
    const syms = await vscode.commands.executeCommand('vscode.executeDocumentSymbolProvider', hdoc.uri);
    assert.ok(syms.some((s) => s.name === 'a') && syms.some((s) => s.name === 'b'), JSON.stringify(syms.map((s) => s.name)));
    await edit(hdoc, original);
});

test('Go to type definition and go to implementations', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const sdoc = await vscode.workspace.openTextDocument(path.join(folder, 'shapes.cy'));
    await vscode.window.showTextDocument(sdoc);
    const line = (loc) => (loc.targetRange || loc.range).start.line;
    const target = (loc) => (loc.targetUri || loc.uri).toString();

    // A local of a struct type, and a parameter that borrows one.
    let locs = await until('the type of `sq`', async () => {
        const l = await vscode.commands.executeCommand('vscode.executeTypeDefinitionProvider', sdoc.uri, positionOf(sdoc, 'sq.area', 1));
        return l.length > 0 ? l : null;
    });
    assert.strictEqual(target(locs[0]), sdoc.uri.toString());
    assert.strictEqual(line(locs[0]), positionOf(sdoc, 'type Square').line);
    locs = await vscode.commands.executeCommand('vscode.executeTypeDefinitionProvider', sdoc.uri, positionOf(sdoc, 'r.w + 1'));
    assert.strictEqual(line(locs[0]), positionOf(sdoc, 'type Rect').line);

    // The trait: the two types. A call through the trait: the two methods.
    locs = await vscode.commands.executeCommand('vscode.executeImplementationProvider', sdoc.uri, positionOf(sdoc, 'Shape trait', 1));
    assert.deepStrictEqual(locs.map(line).sort((a, b) => a - b), [positionOf(sdoc, 'type Square').line, positionOf(sdoc, 'type Rect').line]);
    locs = await vscode.commands.executeCommand('vscode.executeImplementationProvider', sdoc.uri, positionOf(sdoc, 'shape.area', 7));
    assert.deepStrictEqual(locs.map(line).sort((a, b) => a - b), [positionOf(sdoc, 'fn (&Square) area').line, positionOf(sdoc, 'fn (&Rect) area').line]);
});

test('Expand selection and the link of a module path', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const sdoc = await vscode.workspace.openTextDocument(path.join(folder, 'shapes.cy'));
    const at = positionOf(sdoc, 'r.w + 1', 2);
    const chains = await vscode.commands.executeCommand('vscode.executeSelectionRangeProvider', sdoc.uri, [at]);
    const texts = [];
    for (let r = chains[0]; r; r = r.parent) texts.push(sdoc.getText(r.range));
    assert.deepStrictEqual(texts.slice(0, 5), ['w', 'r.w + 1', '(r.w + 1)', 'side: unit.double(r.w + 1)', '{side: unit.double(r.w + 1)}']);
    assert.ok(texts.some((text) => text.startsWith('fn widest') && text.endsWith('return sq.area()')), JSON.stringify(texts));
    assert.strictEqual(texts[texts.length - 1], sdoc.getText());

    const links = await vscode.commands.executeCommand('vscode.executeLinkProvider', sdoc.uri);
    assert.strictEqual(links.length, 1);
    assert.strictEqual(sdoc.getText(links[0].range), './unit.cy');
    assert.strictEqual(links[0].target.fsPath.toLowerCase(), path.join(folder, 'unit.cy').toLowerCase());
});

test('The names in the braces of a use: hover, definition, the link of the path and completion', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const bdoc = await vscode.workspace.openTextDocument(path.join(folder, 'braces.cy'));
    await vscode.window.showTextDocument(bdoc);
    const unit = path.join(folder, 'unit.cy').toLowerCase();

    // An item is the declaration of the module.
    const hovers = await until('the hover of an item', async () => {
        const h = await vscode.commands.executeCommand('vscode.executeHoverProvider', bdoc.uri, positionOf(bdoc, 'double,', 1));
        return h.length > 0 ? h : null;
    });
    assert.ok(hoverText(hovers).includes('fn double(a int) -> int'), hoverText(hovers));
    const defs = await vscode.commands.executeCommand('vscode.executeDefinitionProvider', bdoc.uri, positionOf(bdoc, 'double,', 1));
    assert.strictEqual((defs[0].targetUri || defs[0].uri).fsPath.toLowerCase(), unit);

    // The path is on the line of the `}`. `math` is not a file.
    const links = await vscode.commands.executeCommand('vscode.executeLinkProvider', bdoc.uri);
    assert.strictEqual(links.length, 1);
    assert.strictEqual(bdoc.getText(links[0].range), './unit.cy');
    assert.strictEqual(links[0].range.start.line, 2);
    assert.strictEqual(links[0].target.fsPath.toLowerCase(), unit);

    // In the braces: what the module declares.
    const list = await vscode.commands.executeCommand('vscode.executeCompletionItemProvider', bdoc.uri, positionOf(bdoc, 'cos, pi', 5));
    const labels = list.items.map((item) => item.label.label || item.label);
    assert.ok(labels.includes('sin'), labels.slice(0, 20).join(' '));
    assert.ok(labels.includes('sqrt'), labels.slice(0, 20).join(' '));
    assert.ok(!labels.includes('double'), 'a name of the scope is listed in the braces');
});

test('A change that another program writes to a module is seen', async () => {
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const sdoc = await vscode.workspace.openTextDocument(path.join(folder, 'shapes.cy'));
    await vscode.window.showTextDocument(sdoc);
    const libFile = path.join(folder, 'unit.cy');
    const before = fs.readFileSync(libFile, 'utf8');
    await until('no diagnostics', () => vscode.languages.getDiagnostics(sdoc.uri).filter((d) => d.severity === vscode.DiagnosticSeverity.Error).length === 0);
    try {
        // Not through the editor: the file watcher tells the server.
        fs.writeFileSync(libFile, before.replace('fn double', 'fn triple'));
        const diags = await until('the error of the renamed function', () => {
            const d = vscode.languages.getDiagnostics(sdoc.uri).filter((x) => x.message.includes('double'));
            return d.length > 0 ? d : null;
        });
        assert.ok(diags[0].message.includes('Cannot find the symbol `double`'), diags[0].message);
    } finally {
        fs.writeFileSync(libFile, before);
    }
    await until('the error to go away', () => vscode.languages.getDiagnostics(sdoc.uri).filter((d) => d.severity === vscode.DiagnosticSeverity.Error).length === 0);
});

test('The commands of the extension and the programs it finds', async () => {
    const commands = await vscode.commands.getCommands(true);
    for (const name of ['cyber.restartServer', 'cyber.runFile', 'cyber.showOutput']) {
        assert.ok(commands.includes(name), name);
    }
    const ext = vscode.extensions.all.find((e) => e.packageJSON && e.packageJSON.name === 'cyber' && e.exports && e.exports.serverCommand);
    assert.ok(ext, 'the extension exports its lookups');
    // The server of the test is the one the setting names.
    assert.strictEqual(ext.exports.serverCommand(), vscode.workspace.getConfiguration('cyber').get('lsp.path'));
    assert.strictEqual(ext.exports.findProgram('no-such-program-of-cyber'), undefined);

    // Run File starts a task that runs the file.
    const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const ended = new Promise((resolve) => {
        const sub = vscode.tasks.onDidEndTaskProcess((e) => {
            if (e.execution.task.definition.type === 'cyber') {
                sub.dispose();
                resolve(e);
            }
        });
    });
    await vscode.commands.executeCommand('cyber.runFile', vscode.Uri.file(path.join(folder, 'lib.cy')));
    const end = await Promise.race([ended, sleep(20000).then(() => null)]);
    assert.ok(end, 'the task ended');
    assert.strictEqual(end.execution.task.definition.file, path.join(folder, 'lib.cy'));
});

test('The server is restarted by the command and answers again', async () => {
    await vscode.commands.executeCommand('cyber.restartServer');
    const hovers = await until('a hover after the restart', async () => {
        const h = await vscode.commands.executeCommand('vscode.executeHoverProvider', doc.uri, positionOf(doc, 'add(1', 1));
        return h.length > 0 ? h : null;
    });
    assert.ok(hoverText(hovers).includes('fn add('));
});

exports.run = async function run() {
    let failed = 0;
    for (const t of tests) {
        try {
            await t.fn();
            console.log(`  ok    ${t.name}`);
        } catch (err) {
            failed += 1;
            console.log(`  FAIL  ${t.name}\n        ${String(err && err.stack ? err.stack : err).split('\n').join('\n        ')}`);
        }
    }
    console.log(`${tests.length - failed} of ${tests.length} passed`);
    if (failed > 0) throw new Error(`${failed} test(s) failed.`);
};
