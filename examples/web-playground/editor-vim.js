// An optional Vim keymap for the editor of the playground and of the tour. It is off until the reader
// turns it on, and the choice is kept in localStorage (`cyber-vim`) for both pages.
//
// `checkbox` turns it on and off. `modeElem` shows the mode (normal, insert, visual) while it is on.

function setupVimToggle(editor, checkbox, modeElem) {
    const KEY = 'cyber-vim';

    function apply(on) {
        editor.setOption('keyMap', on ? 'vim' : 'default');
        modeElem.textContent = on ? 'normal' : '';
        checkbox.checked = on;
    }

    let stored = false;
    try { stored = localStorage.getItem(KEY) === '1'; } catch (err) { /* private mode */ }
    apply(stored);

    checkbox.addEventListener('change', () => {
        apply(checkbox.checked);
        try { localStorage.setItem(KEY, checkbox.checked ? '1' : '0'); } catch (err) { /* private mode */ }
        editor.focus();
    });
    editor.on('vim-mode-change', e => {
        // In insert mode the key map is `vim-insert`.
        if (!String(editor.getOption('keyMap')).startsWith('vim')) return;
        modeElem.textContent = e.subMode ? e.mode + ' ' + e.subMode : e.mode;
    });
}
