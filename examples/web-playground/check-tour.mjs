// Checks the lessons of the tour (`tour.md`) on the WebAssembly build, the same one that the page runs.
//
//   node examples/web-playground/check-tour.mjs      (or `task tour:check`)
//
// It needs `cyber.wasm` next to this file: `task playground:build`.
// For each lesson:
//   - the starter program runs without an error, unless it is marked `fails`
//   - a lesson with a solution is a task: the starter must not print the expected output already,
//     and the solution must print exactly the expected output
//   - a lesson without a solution prints the expected output with its starter, when it has one

import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const dir = path.dirname(fileURLToPath(import.meta.url));

// `wasi.js` is a plain script for a browser worker. It declares `createWasi` at its top level.
const createWasi = vm.runInThisContext(fs.readFileSync(path.join(dir, 'wasi.js'), 'utf8') + '\ncreateWasi;');
const parseTour = vm.runInThisContext(fs.readFileSync(path.join(dir, 'tour-parse.js'), 'utf8') + '\nparseTour;');

const wasmPath = path.join(dir, 'cyber.wasm');
if (!fs.existsSync(wasmPath)) {
    console.error('Missing ' + wasmPath + '. Build it with `task playground:build`.');
    process.exit(2);
}
const module = new WebAssembly.Module(fs.readFileSync(wasmPath));

function run(src) {
    const out = new TextDecoder();
    const err = new TextDecoder();
    let stdout = '';
    let stderr = '';
    const wasi = createWasi({
        args: ['cyber', './main.cy'],
        files: { './main.cy': src },
        stdout: bytes => { stdout += out.decode(bytes, { stream: true }); },
        stderr: bytes => { stderr += err.decode(bytes, { stream: true }); },
    });
    let code;
    try {
        code = wasi.start(new WebAssembly.Instance(module, wasi.imports));
    } catch (e) {
        code = 1;
        stderr += 'The VM stopped: ' + String(e.message || e) + '\n';
    }
    return { code, stdout, stderr };
}

const lessons = parseTour(fs.readFileSync(path.join(dir, 'tour.md'), 'utf8'));
let failed = 0;

function fail(lesson, what, res) {
    failed++;
    console.error('FAIL ' + lesson.id + ': ' + what);
    if (res) console.error((res.stdout + res.stderr).trimEnd().split('\n').slice(0, 12).map(l => '    ' + l).join('\n'));
}

for (const lesson of lessons) {
    if (!lesson.starter) {
        fail(lesson, 'no `cy editor` block');
        continue;
    }
    const starter = run(lesson.starter);
    if (lesson.fails) {
        if (starter.code === 0) fail(lesson, 'the starter is marked `fails` but ran without an error', starter);
    } else if (starter.code !== 0) {
        fail(lesson, 'the starter ends with exit code ' + starter.code, starter);
    }

    if (lesson.solution !== null) {
        if (lesson.expect === null) {
            fail(lesson, 'a solution without an `expect` block');
            continue;
        }
        if (starter.code === 0 && starter.stdout === lesson.expect) fail(lesson, 'the starter already prints the expected output');
        const solved = run(lesson.solution);
        if (solved.code !== 0) fail(lesson, 'the solution ends with exit code ' + solved.code, solved);
        else if (solved.stdout !== lesson.expect) fail(lesson, 'the solution does not print the expected output', solved);
    } else if (lesson.expect !== null && starter.stdout !== lesson.expect) {
        fail(lesson, 'the starter does not print the expected output', starter);
    }
}

console.log(lessons.length + ' lessons, ' + failed + ' failed.');
process.exit(failed === 0 ? 0 : 1);
