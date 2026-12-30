// The client of the Cyber language server. It starts `cyber-lsp` and leaves the rest to the protocol.
// Syntax highlighting does not depend on it: without the server the extension still colors the source.

const fs = require('fs');
const os = require('os');
const path = require('path');
const vscode = require('vscode');
const { LanguageClient, State, TransportKind } = require('vscode-languageclient/node');

/** @type {LanguageClient | undefined} */
let client;
/** @type {vscode.LanguageStatusItem | undefined} */
let status;

const exe = (name) => (process.platform === 'win32' ? `${name}.exe` : name);

function isFile(file) {
    try {
        return fs.statSync(file).isFile();
    } catch (err) {
        return false;
    }
}

/** The folders that the installers put `cyber` and `cyber-lsp` in. */
function installDirs() {
    if (process.platform === 'win32') {
        const dirs = [];
        for (const base of [process.env.ProgramFiles, process.env.ProgramW6432, process.env.LOCALAPPDATA && path.join(process.env.LOCALAPPDATA, 'Programs')]) {
            if (base) dirs.push(path.join(base, 'cyberscript'));
        }
        return dirs;
    }
    return ['/usr/local/bin', '/opt/homebrew/bin', '/home/linuxbrew/.linuxbrew/bin', path.join(os.homedir(), '.local', 'bin')];
}

/**
 * The path of the program `name`: in `PATH`, then in the folders of the installers. An editor that was started
 * from the desktop does not always have the `PATH` of the shell, and a `PATH` that an installer changed reaches a
 * running editor only after a restart. Undefined when it is in neither.
 */
function findProgram(name) {
    const dirs = (process.env.PATH || '').split(path.delimiter).filter((dir) => dir.length > 0).concat(installDirs());
    for (const dir of dirs) {
        const file = path.join(dir, exe(name));
        if (isFile(file)) return file;
    }
    return undefined;
}

function serverCommand() {
    const configured = vscode.workspace.getConfiguration('cyber').get('lsp.path');
    if (typeof configured === 'string' && configured.length > 0) return configured;
    return findProgram('cyber-lsp') || 'cyber-lsp';
}

/** The `cyber` that runs a file: the setting, the one next to the server, then the one that is found. */
function cyberCommand() {
    const configured = vscode.workspace.getConfiguration('cyber').get('path');
    if (typeof configured === 'string' && configured.length > 0) return configured;
    const server = serverCommand();
    if (path.isAbsolute(server)) {
        const sibling = path.join(path.dirname(server), exe('cyber'));
        if (isFile(sibling)) return sibling;
    }
    return findProgram('cyber') || 'cyber';
}

function setStatus(text, detail, severity) {
    if (!status) return;
    status.text = text;
    status.detail = detail;
    status.severity = severity;
}

/** Runs the Cyber file of the active editor in a terminal of the editor, after saving it. */
async function runFile(uri) {
    const target = uri instanceof vscode.Uri ? uri : vscode.window.activeTextEditor && vscode.window.activeTextEditor.document.uri;
    if (!target || target.scheme !== 'file') {
        vscode.window.showWarningMessage('Save the file first: `cyber` runs a file on disk.');
        return;
    }
    const doc = vscode.workspace.textDocuments.find((d) => d.uri.toString() === target.toString());
    if (doc && doc.isDirty && !(await doc.save())) return;
    const folder = vscode.workspace.getWorkspaceFolder(target);
    // The program and the file are arguments of their own: no shell reads them, so a path with spaces needs no quotes.
    const task = new vscode.Task(
        { type: 'cyber', file: target.fsPath },
        // A file outside of the folders of the window, or a window without one, has no workspace to belong to.
        folder || vscode.TaskScope.Global,
        `run ${path.basename(target.fsPath)}`,
        'cyber',
        new vscode.ProcessExecution(cyberCommand(), [target.fsPath], { cwd: path.dirname(target.fsPath) })
    );
    task.presentationOptions = { reveal: vscode.TaskRevealKind.Always, panel: vscode.TaskPanelKind.Dedicated, clear: true };
    await vscode.tasks.executeTask(task);
}

async function startClient() {
    if (!vscode.workspace.getConfiguration('cyber').get('lsp.enabled', true)) {
        setStatus('cyber-lsp: off', 'Turned off by `cyber.lsp.enabled`.', vscode.LanguageStatusSeverity.Information);
        return;
    }
    // The stdio transport adds `--stdio` to the arguments.
    const command = serverCommand();
    const serverOptions = { command, transport: TransportKind.stdio };
    const clientOptions = {
        // Documents that were never saved are checked too.
        documentSelector: [
            { scheme: 'file', language: 'cyber' },
            { scheme: 'untitled', language: 'cyber' },
        ],
    };
    const started = new LanguageClient('cyber', 'Cyber Language Server', serverOptions, clientOptions);
    client = started;
    // A server that stops later (it crashed, or the client gave up restarting it) no longer answers.
    started.onDidChangeState((event) => {
        if (client === started && event.newState === State.Stopped) {
            setStatus('cyber-lsp: not running', command, vscode.LanguageStatusSeverity.Warning);
        }
    });
    setStatus('cyber-lsp: starting', command, vscode.LanguageStatusSeverity.Information);
    try {
        await started.start();
        if (client === started) {
            const info = started.initializeResult && started.initializeResult.serverInfo;
            setStatus(info ? `${info.name} ${info.version || ''}`.trim() : 'cyber-lsp', command, vscode.LanguageStatusSeverity.Information);
        }
    } catch (err) {
        // Only if no other client took its place meanwhile.
        if (client === started) {
            client = undefined;
        }
        setStatus('cyber-lsp: not running', command, vscode.LanguageStatusSeverity.Warning);
        vscode.window.showWarningMessage(
            `The Cyber language server could not be started (${command}). ` +
            'Install Cyber, or build the server with `zig build lsp` and set `cyber.lsp.path`, or turn off `cyber.lsp.enabled`.'
        );
    }
}

async function stopClient() {
    const running = client;
    client = undefined;
    if (!running) {
        return;
    }
    try {
        await running.stop();
    } catch (err) {
        // A client that never came up has nothing to stop.
    }
}

// Starts and stops run one after another. A restart while the server is still starting, or two changes of
// the settings in a row, would otherwise leave a server running that nothing refers to.
let queue = Promise.resolve();

function enqueue(fn) {
    queue = queue.then(fn, fn);
    return queue;
}

const start = () => enqueue(startClient);
const stop = () => enqueue(stopClient);
const restart = () => enqueue(async () => {
    await stopClient();
    await startClient();
});

async function activate(context) {
    status = vscode.languages.createLanguageStatusItem('cyber.server', { language: 'cyber' });
    status.name = 'Cyber Language Server';
    status.command = { command: 'cyber.restartServer', title: 'Restart' };
    context.subscriptions.push(
        status,
        vscode.commands.registerCommand('cyber.restartServer', restart),
        vscode.commands.registerCommand('cyber.runFile', runFile),
        vscode.commands.registerCommand('cyber.showOutput', () => client && client.outputChannel.show()),
        vscode.workspace.onDidChangeConfiguration((event) => {
            if (event.affectsConfiguration('cyber.lsp')) {
                return restart();
            }
            return undefined;
        })
    );
    await start();
    // For the tests of the extension.
    return { findProgram, serverCommand, cyberCommand };
}

function deactivate() {
    return stop();
}

module.exports = { activate, deactivate };
