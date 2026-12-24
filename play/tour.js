// The interactive tour. It reads the lessons from `tour.md` (see `tour-parse.js` for the format), shows one
// lesson at a time and runs its program with the same worker as the playground (`worker.js`).
//
// The lesson is kept in the URL fragment (`#variables`). What the reader typed and which lessons are
// solved are kept in localStorage.

(function () {
    'use strict';

    const STORE_KEY = 'cyber-tour';
    const $ = id => document.getElementById(id);

    const lessonElem = $('lesson');
    const contentsElem = $('contents');
    const contentsButton = $('contents-button');
    const positionElem = $('position');
    const progressElem = $('progress');
    const output = $('output');
    const status = $('status');
    const result = $('result');
    const runButton = $('run');
    const stopButton = $('stop');
    const resetButton = $('reset');
    const solutionButton = $('solution');
    const prevButton = $('prev');
    const nextButton = $('next');

    // ---------------------------------------------------------------- theme
    $('theme-button').onclick = () => {
        const next = document.documentElement.dataset.theme === 'light' ? 'dark' : 'light';
        document.documentElement.dataset.theme = next;
        try { localStorage.setItem('cyber-theme', next); } catch (err) { /* private mode */ }
    };

    // ---------------------------------------------------------------- store
    let store = { done: {}, code: {} };
    try {
        const saved = JSON.parse(localStorage.getItem(STORE_KEY) || 'null');
        if (saved && typeof saved === 'object') {
            store.done = saved.done && typeof saved.done === 'object' ? saved.done : {};
            store.code = saved.code && typeof saved.code === 'object' ? saved.code : {};
        }
    } catch (err) {
        // A broken or unavailable store starts empty.
    }
    function save() {
        try { localStorage.setItem(STORE_KEY, JSON.stringify(store)); } catch (err) { /* private mode */ }
    }

    // --------------------------------------------------------------- editor
    const editor = CodeMirror.fromTextArea($('editor'), {
        theme: 'tour',
        mode: 'cyber',
        lineNumbers: true,
        indentUnit: 4,
        styleActiveLine: true,
        gutters: ['CodeMirror-lint-markers', 'CodeMirror-linenumbers'],
        extraKeys: {
            'Ctrl-Space': cm => lsp.complete(cm),
            'Ctrl-Enter': () => run(),
            'Cmd-Enter': () => run(),
            Tab: cm => cm.execCommand('indentMore'),
            'Shift-Tab': cm => cm.execCommand('indentLess'),
        },
    });

    setupVimToggle(editor, $('vim'), $('vim-mode'));

    // The language server marks errors while you type. Without `cyber-lsp.wasm` the tour still runs programs.
    const lsp = createLspClient(editor, {
        onStatus(ok) {
            if (ok) editor.setOption('lint', { getAnnotations: lsp.lint, async: true, delay: 300 });
        },
    });

    // -------------------------------------------------------------- lessons
    let lessons = [];
    let current = null;
    // True while the editor is filled by the page and not by the reader.
    let loading = false;

    editor.on('change', () => {
        if (loading || !current) return;
        if (editor.getValue() === current.starter) delete store.code[current.id];
        else store.code[current.id] = editor.getValue();
        save();
    });

    function escapeHtml(s) {
        return s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
    }

    // Inline Markdown: `code` and [text](url). Everything is escaped first, so the text of `tour.md` never
    // becomes markup by accident.
    function inline(text) {
        const parts = text.split(/(`[^`]+`)/);
        let html = '';
        for (const part of parts) {
            if (part.length > 1 && part.startsWith('`') && part.endsWith('`')) {
                html += '<code>' + escapeHtml(part.slice(1, -1)) + '</code>';
            } else {
                html += escapeHtml(part).replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (m, label, url) => {
                    // Only a relative link or an http(s) link becomes a link.
                    if (/^[a-z][a-z0-9+.-]*:/i.test(url) && !/^https?:/i.test(url)) return m;
                    const external = /^https?:/i.test(url);
                    return '<a href="' + url + '"' + (external ? ' target="_blank" rel="noopener"' : '') + '>' + label + '</a>';
                });
            }
        }
        return html;
    }

    // Colors a code example with the mode of the editor.
    function highlight(target, text) {
        const mode = CodeMirror.getMode({ indentUnit: 4 }, 'cyber');
        const state = CodeMirror.startState(mode);
        const lines = text.replace(/\n$/, '').split('\n');
        lines.forEach((line, n) => {
            const stream = new CodeMirror.StringStream(line, 4);
            if (line === '' && mode.blankLine) mode.blankLine(state);
            while (!stream.eol()) {
                const style = mode.token(stream, state);
                const piece = stream.current();
                if (style) {
                    const span = document.createElement('span');
                    span.className = style.split(/\s+/).map(s => 'cm-' + s).join(' ');
                    span.textContent = piece;
                    target.appendChild(span);
                } else {
                    target.appendChild(document.createTextNode(piece));
                }
                stream.start = stream.pos;
            }
            if (n < lines.length - 1) target.appendChild(document.createTextNode('\n'));
        });
    }

    function renderLesson(lesson) {
        lessonElem.textContent = '';
        const chapter = document.createElement('div');
        chapter.className = 'chapter';
        chapter.textContent = lesson.chapter;
        lessonElem.appendChild(chapter);
        const title = document.createElement('h1');
        title.textContent = lesson.title;
        lessonElem.appendChild(title);

        for (const block of lesson.blocks) {
            if (block.type === 'p') {
                const p = document.createElement('p');
                p.innerHTML = inline(block.text);
                lessonElem.appendChild(p);
            } else if (block.type === 'ul') {
                const ul = document.createElement('ul');
                for (const item of block.items) {
                    const li = document.createElement('li');
                    li.innerHTML = inline(item);
                    ul.appendChild(li);
                }
                lessonElem.appendChild(ul);
            } else if (block.type === 'code') {
                const pre = document.createElement('pre');
                const code = document.createElement('code');
                code.className = 'cm-s-tour';
                if (block.lang === 'cy') highlight(code, block.text);
                else code.textContent = block.text.replace(/\n$/, '');
                pre.appendChild(code);
                lessonElem.appendChild(pre);
            } else if (block.type === 'note') {
                const note = document.createElement('div');
                note.className = 'note ' + block.kind;
                const label = document.createElement('span');
                label.className = 'label';
                label.textContent = block.label;
                note.appendChild(label);
                const body = document.createElement('span');
                body.innerHTML = inline(block.text);
                note.appendChild(body);
                lessonElem.appendChild(note);
            }
        }
        lessonElem.scrollTop = 0;
        lessonElem.parentElement.scrollTop = 0;
    }

    function renderContents() {
        contentsElem.textContent = '';
        let list = null;
        let chapter = null;
        lessons.forEach((lesson, n) => {
            if (lesson.chapter !== chapter) {
                chapter = lesson.chapter;
                const head = document.createElement('div');
                head.className = 'chapter';
                head.textContent = chapter;
                contentsElem.appendChild(head);
                list = document.createElement('ol');
                list.start = n + 1;
                contentsElem.appendChild(list);
            }
            const li = document.createElement('li');
            const a = document.createElement('a');
            a.href = '#' + lesson.id;
            a.textContent = lesson.title;
            if (store.done[lesson.id]) a.classList.add('done');
            if (lesson === current) a.classList.add('current');
            li.appendChild(a);
            list.appendChild(li);
        });
        const solved = lessons.filter(l => store.done[l.id]).length;
        progressElem.textContent = solved + ' / ' + lessons.length + ' solved';
    }

    function showContents(open) {
        contentsElem.hidden = !open;
        contentsButton.setAttribute('aria-expanded', String(open));
    }
    contentsButton.onclick = () => showContents(contentsElem.hidden);
    contentsElem.addEventListener('click', e => {
        if (e.target.closest('a')) showContents(false);
    });
    // A click outside of the list, or Escape, closes it.
    document.addEventListener('click', e => {
        if (contentsElem.hidden) return;
        if (!contentsElem.contains(e.target) && e.target !== contentsButton) showContents(false);
    });
    document.addEventListener('keydown', e => {
        if (e.key === 'Escape') showContents(false);
    });

    function setResult(text, className) {
        result.textContent = text;
        result.className = 'result ' + (className || '');
    }

    function open(lesson) {
        // A program of the lesson that is left would print into this one.
        if (running) stop();
        current = lesson;
        const n = lessons.indexOf(lesson);
        document.title = lesson.title + ' - A Tour of Cyber';
        positionElem.textContent = (n + 1) + ' of ' + lessons.length;
        prevButton.disabled = n === 0;
        nextButton.disabled = n === lessons.length - 1;
        solutionButton.hidden = lesson.solution === null;
        renderLesson(lesson);
        renderContents();

        loading = true;
        editor.setValue(store.code[lesson.id] !== undefined ? store.code[lesson.id] : lesson.starter);
        editor.clearHistory();
        loading = false;

        clearOutput();
        setResult(store.done[lesson.id] ? 'Solved' : '', 'ok');
        if (ready) setStatus('Ready. Ctrl+Enter runs the program.');
    }

    function route() {
        let id = '';
        try {
            id = decodeURIComponent(location.hash.slice(1));
        } catch (err) {
            // A malformed fragment opens the first lesson.
        }
        const lesson = lessons.find(l => l.id === id) || lessons[0];
        if (lesson !== current) open(lesson);
    }

    function go(delta) {
        const n = lessons.indexOf(current) + delta;
        if (n < 0 || n >= lessons.length) return;
        location.hash = '#' + lessons[n].id;
    }
    prevButton.onclick = () => go(-1);
    nextButton.onclick = () => go(1);

    resetButton.onclick = () => {
        if (!current) return;
        editor.setValue(current.starter);
        clearOutput();
        setResult('', '');
        editor.focus();
    };
    solutionButton.onclick = () => {
        if (!current || current.solution === null) return;
        editor.setValue(current.solution);
        editor.focus();
    };

    // -------------------------------------------------------------- running
    let worker = null;
    let ready = false;
    let running = false;
    let pendingRun = false;
    // The standard output of the run, to compare with the expected output of the lesson.
    let stdout = '';
    // The lesson that the run belongs to. The reader can go to another lesson while a program runs.
    let runLesson = null;

    function setStatus(text, className) {
        status.textContent = text;
        status.className = 'status ' + (className || 'muted');
    }

    // A program in a loop can print faster than the page can draw. The output is collected and drawn once per
    // frame, and a run that prints more than the limit is stopped, so that the page stays usable.
    const OUTPUT_LIMIT = 200000;
    let queued = [];
    let printed = 0;
    let drawing = false;

    function draw() {
        drawing = false;
        for (const piece of queued) {
            // Program output is always inserted as text, never as HTML.
            const last = output.lastChild;
            if (last && last.className === piece.className) {
                last.appendChild(document.createTextNode(piece.text));
            } else {
                const span = document.createElement('span');
                span.className = piece.className;
                span.textContent = piece.text;
                output.appendChild(span);
            }
        }
        queued = [];
        output.scrollTop = output.scrollHeight;
    }

    function appendOutput(text, className) {
        if (printed > OUTPUT_LIMIT) return;
        printed += text.length;
        const last = queued[queued.length - 1];
        if (last && last.className === className) last.text += text;
        else queued.push({ text, className });
        if (printed > OUTPUT_LIMIT) {
            queued.push({ text: '\nStopped: the program printed more than ' + OUTPUT_LIMIT + ' characters.\n', className: 'error' });
            stop();
        }
        if (!drawing) {
            drawing = true;
            requestAnimationFrame(draw);
        }
    }

    function clearOutput() {
        queued = [];
        printed = 0;
        output.textContent = '';
    }

    function updateButtons() {
        runButton.disabled = !ready || running;
        stopButton.disabled = !running;
    }

    // Trailing spaces and the last line break do not decide whether a task is solved.
    function normalize(text) {
        return text.split('\n').map(l => l.trimEnd()).join('\n').trimEnd();
    }

    function finish(code, ms) {
        const lesson = runLesson;
        if (code !== 0) {
            setStatus('Exit code ' + code + ' after ' + ms + ' ms.', 'error');
            if (lesson === current) setResult('', '');
            return;
        }
        setStatus('Done in ' + ms + ' ms.', 'success');
        if (!lesson) return;
        if (lesson.expect === null || lesson.solution === null) {
            // Nothing to solve: running the program is enough.
            store.done[lesson.id] = true;
        } else if (normalize(stdout) === normalize(lesson.expect)) {
            store.done[lesson.id] = true;
            if (lesson === current) setResult('Solved', 'ok');
        } else {
            if (lesson === current) setResult('Not yet: the output differs from the task', 'pending');
            return;
        }
        save();
        renderContents();
    }

    function startWorker() {
        ready = false;
        running = false;
        worker = new Worker('worker.js');
        worker.onmessage = (e) => {
            const msg = e.data;
            if (msg.type === 'ready') {
                ready = true;
                $('version').textContent = msg.version;
                setStatus('Ready. Ctrl+Enter runs the program.');
                if (pendingRun) run();
            } else if (msg.type === 'out') {
                stdout += msg.text;
                appendOutput(msg.text, 'out');
            } else if (msg.type === 'err') {
                appendOutput(msg.text, 'error');
            } else if (msg.type === 'done') {
                running = false;
                finish(msg.code, msg.ms);
            } else if (msg.type === 'fail') {
                setStatus(msg.message, 'error');
            }
            updateButtons();
        };
        worker.onerror = (e) => {
            running = false;
            setStatus('The worker failed: ' + e.message, 'error');
            updateButtons();
        };
        updateButtons();
    }

    function run() {
        if (running || !current) return;
        if (!ready) {
            pendingRun = true;
            return;
        }
        pendingRun = false;
        running = true;
        stdout = '';
        runLesson = current;
        clearOutput();
        setResult('', '');
        setStatus('Running...');
        updateButtons();
        worker.postMessage({ type: 'run', src: editor.getValue() });
    }

    function stop() {
        if (!running) return;
        // The run is synchronous inside the worker, so the only way to stop it is to end the worker.
        worker.terminate();
        startWorker();
        setStatus('Stopped. Loading the VM again...', 'error');
    }

    runButton.onclick = run;
    stopButton.onclick = stop;

    // ----------------------------------------------------------------- start
    startWorker();
    fetch('tour.md').then(res => {
        if (!res.ok) throw new Error('Cannot load tour.md (HTTP ' + res.status + ').');
        return res.text();
    }).then(text => {
        lessons = parseTour(text);
        if (lessons.length === 0) throw new Error('tour.md has no lessons.');
        window.addEventListener('hashchange', route);
        route();
    }).catch(err => {
        lessonElem.textContent = String(err.message || err);
    });
})();
