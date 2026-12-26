use t 'test'
use term

-- `display_width` counts the columns that text takes in a terminal.
t.eq(3, term.display_width('abc'))
t.eq(0, term.display_width(''))
-- Wide and fullwidth characters take 2.
t.eq(4, term.display_width('한글'))
t.eq(7, term.display_width('日本語x'))
t.eq(8, term.display_width('ｆｕｌｌ'))
t.eq(2, term.display_width('🙂'))
-- Combining marks, format characters and control characters take 0.
t.eq(1, term.display_width('e\u{301}'))
t.eq(2, term.display_width('a\u{200b}b'))
t.eq(0, term.display_width('\t\n'))
-- A decomposed Hangul syllable (the form of macOS file names) takes 2, as the composed one does.
t.eq(2, term.display_width('\u{1112}\u{1161}\u{11ab}'))
t.eq(2, term.display_width('한'))
-- Escape sequences take 0, so styled text measures as it shows.
t.eq(2, term.display_width('\x1b[31mok\x1b[39m'))
t.eq(4, term.display_width('\x1b]8;;http://x\x07link\x1b]8;;\x07'))
t.eq(2, term.display_width('\x1b(B한'))

-- A skin tone after a wide emoji joins it. On its own it is wide.
t.eq(2, term.display_width('\u{1f44d}\u{1f3fd}'))
t.eq(2, term.display_width('\u{1f3fd}'))
t.eq(3, term.display_width('a\u{1f3fd}'))
-- VS16 asks for the emoji form of a narrow character, which is wide.
t.eq(2, term.display_width('\u{2764}\u{fe0f}'))
t.eq(1, term.display_width('\u{2764}'))
t.eq(2, term.display_width('1\u{fe0f}\u{20e3}'))
t.eq(2, term.display_width('\u{1f642}\u{fe0f}'))
t.eq(0, term.display_width('\u{fe0f}'))
-- The soft hyphen and the signs before digits show; the line separator does not.
t.eq(3, term.display_width('a\u{ad}b'))
t.eq(2, term.display_width('\u{600}1'))
t.eq(2, term.display_width('a\u{2028}b'))

--cytest: pass
