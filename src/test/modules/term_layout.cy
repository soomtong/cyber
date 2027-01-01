use t 'test'
use term

-- wrap: at spaces, long words where they must, line breaks and indentation kept.
t.eq('The quick\nbrown fox\njumps', term.wrap('The quick brown fox jumps', 10))
t.eq('abc\ndef\ngh', term.wrap('abcdefgh', 3))
t.eq('a\nbcd\nef', term.wrap('a bcdef', 3))
t.eq('  a\nb\n\nc', term.wrap('  a b\n\nc', 3))
t.eq('a b', term.wrap('a b   ', 5))
t.eq('', term.wrap('', 5))
t.eq('   ', term.wrap('   ', 5))
-- Wide characters take 2 columns, and combining marks stay with their letter.
t.eq('한글\n한글', term.wrap('한글한글', 5))
t.eq('e\u{301}\ne\u{301}', term.wrap('e\u{301}e\u{301}', 1))
-- A style that goes past a break is turned off at the end of the line and on again after it.
t.eq('\x1b[31maaa\x1b[0m\n\x1b[31mbbb\x1b[39m', term.wrap(term.paint('aaa bbb', {fg: .red}), 3))
t.eq('\x1b[38;5;200mab\x1b[0m\n\x1b[38;5;200mcd\x1b[0m', term.wrap('\x1b[38;5;200mab cd\x1b[0m', 2))
t.eq('\x1b[1m\x1b[31mab\x1b[0m\n\x1b[1;31mcd', term.wrap('\x1b[1m\x1b[31mab cd', 2))
-- A style that ended before the break is not opened again.
t.eq('\x1b[31ma\x1b[39m\nb', term.wrap(term.paint('a', {fg: .red}) + ' b', 1))
t.eq(true, term.strip(term.wrap(term.paint('one two three', {bold: true}), 5)) == 'one\ntwo\nthree')

-- Codes that stay on until their own off code are kept once, and turned off by it.
t.eq('\x1b[7mab\x1b[0m\n\x1b[7m\x1b[7mab\x1b[0m\n\x1b[7m\x1b[7mab', term.wrap('\x1b[7mab \x1b[7mab \x1b[7mab', 3))
t.eq('\x1b[7mab\x1b[27m\ncd', term.wrap('\x1b[7mab\x1b[27m cd', 3))
t.eq(true, term.wrap('\x1b[7mab '.repeat(2000), 3).len() < 40000)
-- The color of underlines is a color, not codes of its own.
t.eq('\x1b[31;58;2;255;0;40mab\x1b[0m\n\x1b[31;58;2;255;0;40mcd', term.wrap('\x1b[31;58;2;255;0;40mab cd', 2))
-- A word of only escapes does not break a line, and the spaces before it wait.
t.eq('aaa\x1b[0m', term.wrap('aaa \x1b[0m', 3))
t.eq('ab\n\tcd', term.wrap('ab \tcd', 2))
-- Spaces at the start that do not fit with the word are left out.
t.eq('a', term.wrap('     a', 3))
t.eq('hello', term.wrap(' hello', 5))
t.eq('\x1b[31mhello', term.wrap('\x1b[31m hello', 5))
-- A wide character alone on a line of width 1.
t.eq('한\n글', term.wrap('한글', 1))
-- An escape that is cut short is left out.
t.eq('a..', term.truncate('a\x1b[1한글한글', 4, '..'))
-- The emoji sequences measure as display_width does.
t.eq(2, term.display_width('\u{261d}\u{fe0f}\u{1f3fb}'))
t.eq(4, term.display_width('\u{1f44d}\u{1f3fd}\u{1f3fd}'))
t.eq('\u{261d}\u{fe0f}\u{1f3fb}a…', term.truncate('\u{261d}\u{fe0f}\u{1f3fb}abc', 4))

-- slice: columns, with the styles that are on there.
t.eq('llo w', term.slice('hello world', 2, 7))
t.eq('\x1b[31mel\x1b[0m', term.slice(term.paint('hello', {fg: .red}), 1, 3))
t.eq('', term.slice('hello', 3, 3))
t.eq('lo', term.slice('hello', 3, 10))
t.eq('', term.slice('hello', 7, 9))
t.eq('', term.slice('한', 1, 1))
t.eq('', term.slice('b한', 2, 2))
t.eq(' ', term.slice('한', 1, 2))
t.eq(' ', term.slice('한', 0, 1))
-- A wide character that an edge cuts becomes spaces.
t.eq(' b', term.slice('a한b', 2, 4))
t.eq('a ', term.slice('a한b', 0, 2))
t.eq('한', term.slice('a한b', 1, 3))
t.eq('e\u{301}', term.slice('e\u{301}x', 0, 1))
-- strip keeps bytes that are not valid UTF-8.
t.eq('\xffab', term.strip('\xffa\x1b[0mb'))

-- truncate: `…` when the text is wider.
t.eq('hello', term.truncate('hello', 5))
t.eq('hello w…', term.truncate('hello world', 8))
t.eq('hello…', term.truncate('hello world', 6, '…'))
t.eq('hell...', term.truncate('hello world', 7, '...'))
t.eq('', term.truncate('hello', 0))
t.eq('\x1b[31mhello\x1b[0m…', term.truncate(term.paint('hello world', {fg: .red}), 6))
t.eq('한…', term.truncate('한글한글', 4))
t.eq('a…', term.truncate('a한글', 3))

-- table.
t.eq('name      size\n--------  ----\na.txt       12\nnotes.md  3400',
    term.table({{'name', 'size'}, {'a.txt', '12'}, {'notes.md', '3400'}}, {align: {.left, .right}}))
t.eq('a  b\nc', term.table({{'a', 'b'}, {'c'}}, {header: false}))
t.eq('a\n-\nb', term.table({{'a', ''}, {'b', ''}}))
t.eq(' x    y\nlong  z', term.table({{'x', 'y'}, {'long', 'z'}}, {header: false, align: {.center}}))
t.eq('┌──────┬───┐\n│ 이름 │ n │\n├──────┼───┤\n│ a    │ 1 │\n└──────┴───┘', term.table({{'이름', 'n'}, {'a', '1'}}, {border: true}))
t.eq('', term.table({}))
-- Styled cells line up by what they show.
t.eq('\x1b[31mok\x1b[39m    1\nfail  2', term.table({{term.paint('ok', {fg: .red}), '1'}, {'fail', '2'}}, {header: false}))

-- Cursor codes.
t.eq('\x1b[3A', term.cursor_up(3))
t.eq('', term.cursor_up(0))
t.eq('\x1b[2B', term.cursor_down(2))
t.eq('\x1b[1G', term.cursor_column(0))
t.eq('\r\x1b[2K', term.clear_line())
t.eq('\x1b[J', term.clear_below())
t.eq('\x1b[?25l\x1b[?25h', term.hide_cursor() + term.show_cursor())
-- A test does not run in a terminal.
t.eq(false, term.interactive(.stderr))

-- Progress: nothing is drawn without a terminal, and `line` shows what would be.
bar := term.progress(10, 'copy')
bar.add(4)
t.eq(4, bar.count())
t.eq('copy [█████████░░░░░░░░░░░░░░░] 40% 4/10', bar.line(40))
t.eq('copy 40% 4/10', bar.line(15))
t.eq('copy 40% …', bar.line(10))
bar.set(12)
t.eq('copy [█████████] 100% 10/10', bar.line(27))
bar.finish()
count := term.progress(0, 'rows')
count.add(3)
t.eq('rows 3', count.line(40))

--cytest: pass
