// The script of the docs site: the manual (docs.html) and the API reference (api.html).
// gen-docs.cy embeds it at the end of both pages, after highlight.js on the manual.

(function () {
    'use strict';

    const root = document.documentElement;
    const main = document.querySelector('main');
    const sidebar = document.querySelector('.sidebar');

    // ---------------------------------------------------------------- theme
    // The theme is set before the first paint by a script in the head. This only switches it.
    const themeButton = document.getElementById('theme-button');
    if (themeButton) {
        themeButton.onclick = () => {
            const next = root.dataset.theme === 'light' ? 'dark' : 'light';
            root.dataset.theme = next;
            try { localStorage.setItem('cyber-theme', next); } catch (err) { /* private mode */ }
        };
    }

    // ----------------------------------------------------------- navigation
    const menuButton = document.getElementById('menu-button');
    if (menuButton) {
        menuButton.onclick = () => document.body.classList.toggle('nav-open');
        sidebar.addEventListener('click', e => {
            if (e.target.closest('a')) document.body.classList.remove('nav-open');
        });
        main.addEventListener('click', () => document.body.classList.remove('nav-open'));
    }

    // ---------------------------------------------------------------- notes
    // A blockquote that begins with an emphasized label is a note: `> _Planned Feature_`, `> _Background._ ...`.
    for (const quote of main.querySelectorAll('blockquote')) {
        const label = quote.querySelector('p > em:first-child');
        if (!label) continue;
        const text = label.textContent.trim().toLowerCase();
        if (text.startsWith('planned')) quote.classList.add('note-planned');
        else if (text.startsWith('background')) quote.classList.add('note-background');
    }

    // ----------------------------------------------------------- code tools
    // Every code block gets a Copy button. A Cyber block also gets a link that opens it in the playground.
    function encodeSource(src) {
        const bytes = new TextEncoder().encode(src);
        let bin = '';
        for (const b of bytes) bin += String.fromCharCode(b);
        return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    }

    const hasPlayground = document.body.dataset.playground;
    for (const pre of main.querySelectorAll('pre')) {
        const code = pre.querySelector('code');
        if (!code) continue;
        const tools = document.createElement('div');
        tools.className = 'code-tools';

        if (hasPlayground && code.classList.contains('language-cy')) {
            const link = document.createElement('a');
            link.textContent = 'Playground';
            link.title = 'Open this code in the playground';
            link.target = '_blank';
            link.rel = 'noopener';
            // The link is made on demand: encoding 700 blocks at load time is wasted work.
            link.href = hasPlayground;
            const fill = () => { link.href = hasPlayground + '#code=' + encodeSource(code.textContent); };
            for (const name of ['pointerdown', 'mouseenter', 'focus', 'click']) link.addEventListener(name, fill);
            tools.appendChild(link);
        }

        const copy = document.createElement('button');
        copy.type = 'button';
        copy.textContent = 'Copy';
        copy.onclick = () => {
            const done = () => {
                copy.textContent = 'Copied';
                setTimeout(() => { copy.textContent = 'Copy'; }, 1200);
            };
            if (navigator.clipboard) navigator.clipboard.writeText(code.textContent).then(done, () => {});
        };
        tools.appendChild(copy);
        pre.appendChild(tools);
    }

    // ------------------------------------------------------------ scroll spy
    // Marks the chapter and the section that is at the top of the window, and opens that chapter in the contents.
    const toc = document.querySelector('.toc');
    if (toc) {
        const links = new Map();
        for (const a of toc.querySelectorAll('a[href^="#"]')) links.set(a.getAttribute('href').slice(1), a);
        const headings = Array.from(main.querySelectorAll('h1[id], h2[id]')).filter(h => links.has(h.id));
        let active = null;

        function mark(heading) {
            if (heading === active) return;
            active = heading;
            for (const a of toc.querySelectorAll('a.active')) a.classList.remove('active');
            for (const li of toc.querySelectorAll('li.open')) li.classList.remove('open');
            if (!heading) return;
            const link = links.get(heading.id);
            link.classList.add('active');
            const chapter = link.closest('.toc > ul > li');
            chapter.classList.add('open');
            chapter.querySelector('a').classList.add('active');
            // Keep the marked link in view without moving the page.
            const box = sidebar.getBoundingClientRect();
            const at = link.getBoundingClientRect();
            if (at.top < box.top + 60 || at.bottom > box.bottom - 20) {
                sidebar.scrollTop += at.top - box.top - box.height / 3;
            }
        }

        function update() {
            const line = 90;
            // Binary search for the last heading above the line.
            let lo = 0, hi = headings.length - 1, found = -1;
            while (lo <= hi) {
                const mid = (lo + hi) >> 1;
                if (headings[mid].getBoundingClientRect().top <= line) {
                    found = mid;
                    lo = mid + 1;
                } else {
                    hi = mid - 1;
                }
            }
            mark(found >= 0 ? headings[found] : headings[0]);
        }

        let pending = false;
        window.addEventListener('scroll', () => {
            if (pending) return;
            pending = true;
            requestAnimationFrame(() => { pending = false; update(); });
        }, { passive: true });
        update();
    }

    // ---------------------------------------------------------------- search
    // Searches the headings and the text below each one. The index is built at the first use.
    const input = document.getElementById('search-input');
    const results = document.getElementById('search-results');
    if (input && results) {
        let index = null;

        // The text of a node without the buttons of its code blocks.
        function textOf(node) {
            if (!node.querySelector('.code-tools')) return node.textContent;
            const copy = node.cloneNode(true);
            for (const tools of copy.querySelectorAll('.code-tools')) tools.remove();
            return copy.textContent;
        }

        function buildIndex() {
            index = [];
            let chapter = '';
            let entry = null;
            for (const node of main.children) {
                if (/^H[1-4]$/.test(node.tagName) && node.id) {
                    const title = node.textContent.replace(/^#/, '').trim();
                    if (node.tagName === 'H1') chapter = title;
                    entry = { id: node.id, title, lower: title.toLowerCase(), chapter, body: '' };
                    index.push(entry);
                } else if (node.tagName === 'BLOCKQUOTE' && node.id) {
                    // An API declaration.
                    const text = node.textContent.trim();
                    const code = node.querySelector('code');
                    const title = (code ? code.textContent : text).trim().slice(0, 120);
                    index.push({ id: node.id, title, lower: title.toLowerCase(), chapter, body: text.toLowerCase(), raw: text });
                } else if (entry) {
                    entry.raw = (entry.raw || '') + ' ' + textOf(node);
                }
            }
            for (const e of index) {
                e.raw = (e.raw || '').replace(/\s+/g, ' ');
                e.body = e.raw.toLowerCase();
            }
        }

        function escapeHtml(s) {
            return s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
        }

        // Marks the words in the text. The words are found in the text itself, in one pass, and each piece is
        // escaped by itself, so that a word never matches inside a tag or an entity.
        function highlight(text, words) {
            const pattern = words.filter(Boolean).map(w => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|');
            if (!pattern) return escapeHtml(text);
            const re = new RegExp(pattern, 'ig');
            let html = '';
            let last = 0;
            let m;
            while ((m = re.exec(text)) !== null) {
                if (m[0] === '') {
                    re.lastIndex++;
                    continue;
                }
                html += escapeHtml(text.slice(last, m.index)) + '<mark>' + escapeHtml(m[0]) + '</mark>';
                last = m.index + m[0].length;
            }
            return html + escapeHtml(text.slice(last));
        }

        function search() {
            const query = input.value.trim().toLowerCase();
            sidebar.classList.toggle('searching', query.length > 0);
            if (!query) return;
            if (!index) buildIndex();
            const words = query.split(/\s+/);
            const scored = [];
            for (const e of index) {
                let score = 0;
                let ok = true;
                for (const w of words) {
                    if (e.lower.includes(w)) score += e.lower === w ? 30 : e.lower.startsWith(w) ? 20 : 10;
                    else if (e.body.includes(w)) score += 1;
                    else { ok = false; break; }
                }
                if (ok) scored.push({ e, score });
            }
            scored.sort((a, b) => b.score - a.score);
            results.textContent = '';
            if (scored.length === 0) {
                const empty = document.createElement('div');
                empty.className = 'empty';
                empty.textContent = 'No match.';
                results.appendChild(empty);
                return;
            }
            for (const { e, score } of scored.slice(0, 40)) {
                const a = document.createElement('a');
                a.href = '#' + e.id;
                let html = '';
                if (e.chapter && e.chapter !== e.title) html += '<span class="where">' + escapeHtml(e.chapter) + '</span>';
                html += '<span class="title">' + highlight(e.title, words) + '</span>';
                if (score < 10 * words.length) {
                    // A match in the text: show the text around the first word.
                    const at = e.body.indexOf(words[0]);
                    if (at >= 0) {
                        const from = Math.max(0, at - 30);
                        const part = (from > 0 ? '…' : '') + e.raw.slice(from, at + 70) + '…';
                        html += '<span class="snippet">' + highlight(part, words) + '</span>';
                    }
                }
                a.innerHTML = html;
                results.appendChild(a);
            }
        }

        input.addEventListener('input', search);
        input.addEventListener('keydown', e => {
            if (e.key === 'Escape') {
                input.value = '';
                search();
                input.blur();
            } else if (e.key === 'Enter') {
                const first = results.querySelector('a');
                if (first) first.click();
            }
        });
        document.addEventListener('keydown', e => {
            if (e.key !== '/' || e.metaKey || e.ctrlKey || e.altKey) return;
            const t = e.target;
            if (t instanceof HTMLInputElement || t instanceof HTMLTextAreaElement || t.isContentEditable) return;
            e.preventDefault();
            document.body.classList.add('nav-open');
            input.focus();
            input.select();
        });
    }
})();
