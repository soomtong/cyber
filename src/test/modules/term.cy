use t 'test'
use os
use term

-- paint always writes the codes; each part is turned off on its own.
t.eq('\x1b[31mx\x1b[39m', term.paint('x', {fg: .red}))
t.eq('\x1b[1;32mx\x1b[39;22m', term.paint('x', {fg: .green, bold: true}))
t.eq('\x1b[2;3;4;90;44mx\x1b[49;39;24;23;22m', term.paint('x', {fg: .gray, bg: .blue, dim: true, italic: true, underline: true}))
t.eq('\x1b[100mx\x1b[49m', term.paint('x', {bg: .gray}))
-- A code inside that turns off something else (`2` of dim is not `22`) does not turn bold on again.
t.eq('\x1b[1ma\x1b[2mb\x1b[22m', term.paint('a\x1b[2mb', {bold: true}))
t.eq('x', term.paint('x', {}))

-- strip removes CSI and OSC sequences.
t.eq('ab', term.strip(term.paint('a', {fg: .red, bold: true}) + 'b'))
t.eq('link', term.strip('\x1b]8;;https://x\x07link\x1b]8;;\x1b\\'))
t.eq('up', term.strip('\x1b[2Aup\x1b[K'))
t.eq('é', term.strip('é'))
t.eq('a', term.strip('a\x1b['))

-- NO_COLOR, then FORCE_COLOR, then TERM=dumb, then whether the stream is a terminal (not in a test).
saved_no, saved_force, saved_term := os.get_env('NO_COLOR'), os.get_env('FORCE_COLOR'), os.get_env('TERM')
os.unset_env('NO_COLOR')!
os.set_env('FORCE_COLOR', '1')!
t.eq(true, term.color_enabled(.stdout))
t.eq('\x1b[31mx\x1b[39m', term.red('x'))
t.eq('\x1b[33mx\x1b[39m', term.style('x', {fg: .yellow}, .stderr))
os.set_env('NO_COLOR', '1')!
t.eq(false, term.color_enabled(.stdout))
t.eq('x', term.red('x'))
os.set_env('NO_COLOR', '')!
os.set_env('FORCE_COLOR', '0')!
os.set_env('TERM', 'dumb')!
t.eq(false, term.color_enabled(.stderr))
t.eq('x', term.bold('x'))
fn restore(name str, value ?str) -> !void:
    if value |v|:
        os.set_env(name, v)!
    else:
        os.unset_env(name)!

restore('NO_COLOR', saved_no)!
restore('FORCE_COLOR', saved_force)!
restore('TERM', saved_term)!

-- COLUMNS and LINES come first.
saved_cols, saved_lines := os.get_env('COLUMNS'), os.get_env('LINES')
os.set_env('COLUMNS', '100')!
os.set_env('LINES', '30')!
s := term.size().?
t.eq(100, s.columns)
t.eq(30, s.rows)
t.eq(100, term.width())
os.set_env('COLUMNS', 'x')!
t.assert(term.width() > 0)
restore('COLUMNS', saved_cols)!
restore('LINES', saved_lines)!

-- A part inside that turns a style off turns the outer style on again.
t.eq('\x1b[2m\x1b[1min\x1b[22m\x1b[2m out\x1b[22m', term.paint(term.paint('in', {bold: true}) + ' out', {dim: true}))
t.eq('\x1b[34ma \x1b[31mb\x1b[39m\x1b[34m c\x1b[39m', term.paint('a ' + term.paint('b', {fg: .red}) + ' c', {fg: .blue}))
t.eq('\x1b[1ma\x1b[0m\x1b[1mb\x1b[22m', term.paint('a\x1b[0mb', {bold: true}))

-- strip: the short sequences and DCS strings; a cut CSI keeps the byte that cut it.
t.eq('xyzw', term.strip('x\x1b(By\x1b7z\x1bPabc\x1b\\w'))
t.eq('x', term.strip('\x1b[\x1b[31mx'))
t.eq('\nx', term.strip('\x1b[1\nx'))

--cytest: pass
