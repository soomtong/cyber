// Parses `tour.md` into the lessons of the tour. The page (`tour.html`) and the checker (`check-tour.mjs`)
// both use this file, so what is checked is what the page shows.
//
// The format of `tour.md`:
//
//   # Chapter title
//   ## Lesson title
//   Text in a small subset of Markdown: paragraphs, `-` lists, `code`, [links](url), fenced code and notes.
//   A note is a quote that begins with a label: `> _Try it._ ...` or `> _Background._ ...`.
//
//   Fenced blocks with these info strings belong to the lesson and are not part of the text:
//     ```cy editor          the program that the editor starts with
//     ```cy editor fails    the same, for a program that is expected to fail until it is fixed
//     ```cy solution        a program that solves the task
//     ```expect             the output of the solved program
//   A plain ```cy block is an example inside the text.
//
// Returns [{ id, chapter, title, blocks, starter, fails, solution, expect }]. `blocks` is the text as a list of
// { type: 'p' | 'ul' | 'code' | 'note', ... } and is rendered by the page.

function parseTour(source) {
    const lines = source.replace(/\r\n/g, '\n').split('\n');
    const lessons = [];
    const ids = new Set();
    let chapter = '';
    let lesson = null;
    let para = [];
    let list = null;

    function slug(title) {
        let id = title.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
        while (ids.has(id)) id += '-2';
        ids.add(id);
        return id;
    }

    function flush() {
        if (!lesson) return;
        if (para.length > 0) {
            lesson.blocks.push({ type: 'p', text: para.join(' ') });
            para = [];
        }
        if (list) {
            lesson.blocks.push({ type: 'ul', items: list });
            list = null;
        }
    }

    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];

        const fence = /^```(.*)$/.exec(line);
        if (fence) {
            flush();
            const info = fence[1].trim().split(/\s+/).filter(Boolean);
            const body = [];
            for (i++; i < lines.length && !lines[i].startsWith('```'); i++) body.push(lines[i]);
            const text = body.join('\n') + '\n';
            if (!lesson) continue;
            if (info[0] === 'expect') lesson.expect = text;
            else if (info[1] === 'editor') {
                lesson.starter = text;
                lesson.fails = info[2] === 'fails';
            } else if (info[1] === 'solution') lesson.solution = text;
            else lesson.blocks.push({ type: 'code', lang: info[0] || '', text });
            continue;
        }

        if (line.startsWith('# ')) {
            flush();
            chapter = line.slice(2).trim();
            lesson = null;
            continue;
        }
        if (line.startsWith('## ')) {
            flush();
            const title = line.slice(3).trim();
            lesson = { id: slug(title), chapter, title, blocks: [], starter: '', fails: false, solution: null, expect: null };
            lessons.push(lesson);
            continue;
        }
        if (!lesson) continue;

        if (line.trim() === '') {
            flush();
            continue;
        }

        const note = /^>\s*_([^_]+)_\s*(.*)$/.exec(line);
        if (note) {
            flush();
            let text = note[2];
            // The lines of the same quote that follow.
            while (i + 1 < lines.length && lines[i + 1].startsWith('>')) {
                i++;
                text += ' ' + lines[i].replace(/^>\s*/, '');
            }
            const label = note[1].replace(/\.$/, '');
            lesson.blocks.push({ type: 'note', label, kind: label.toLowerCase().startsWith('try') ? 'task' : 'background', text });
            continue;
        }

        const item = /^[-*]\s+(.*)$/.exec(line);
        if (item) {
            if (para.length > 0) flush();
            if (!list) list = [];
            list.push(item[1]);
            continue;
        }

        if (list) flush();
        para.push(line.trim());
    }
    flush();
    return lessons;
}

if (typeof module !== 'undefined' && module.exports) module.exports = { parseTour };
