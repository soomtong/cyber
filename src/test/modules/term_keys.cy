use t 'test'
use term

fn names(bytes str) -> []str:
    res := []str{}
    for term.parse_keys(bytes) |k|:
        res.append(k.name())
    return res

fn eq_names(exp []str, bytes str):
    got := names(bytes)
    t.eq(exp.len(), got.len())
    for 0..exp.len() |i|:
        t.eq(exp[i], got[i])

-- Characters, UTF-8, and the control bytes of Enter, Tab, Backspace and Ctrl.
eq_names({'a', 'A', 'space', '한', '😀'}, 'aA 한😀')
eq_names({'enter', 'enter', 'tab', 'backspace', 'backspace'}, '\r\n\t\x7f\x08')
eq_names({'ctrl+a', 'ctrl+c', 'ctrl+z', 'ctrl+space', 'ctrl+\\', 'ctrl+]', 'ctrl+_'}, '\x01\x03\x1a\x00\x1c\x1d\x1f')
-- Arrows and other keys in CSI and SS3, with Shift, Alt and Ctrl in `1;m`.
eq_names({'up', 'down', 'right', 'left', 'home', 'end'}, '\x1b[A\x1b[B\x1b[C\x1b[D\x1b[H\x1b[F')
eq_names({'up', 'down', 'home', 'end', 'f1', 'f4'}, '\x1bOA\x1bOB\x1bOH\x1bOF\x1bOP\x1bOS')
eq_names({'home', 'insert', 'delete', 'end', 'page_up', 'page_down', 'home', 'end'}, '\x1b[1~\x1b[2~\x1b[3~\x1b[4~\x1b[5~\x1b[6~\x1b[7~\x1b[8~')
eq_names({'f1', 'f5', 'f6', 'f10', 'f11', 'f12'}, '\x1b[11~\x1b[15~\x1b[17~\x1b[21~\x1b[23~\x1b[24~')
eq_names({'shift+up', 'alt+up', 'ctrl+right', 'ctrl+shift+left', 'ctrl+alt+shift+down', 'shift+tab', 'ctrl+delete', 'shift+f1'},
    '\x1b[1;2A\x1b[1;3A\x1b[1;5C\x1b[1;6D\x1b[1;8B\x1b[Z\x1b[3;5~\x1b[1;2P')
-- Alt and a key, Escape alone and twice.
eq_names({'alt+x', 'alt+ctrl+c'.replace('alt+ctrl', 'ctrl+alt'), 'alt+enter', 'escape', 'escape'}, '\x1bx\x1b\x03\x1b\r\x1b\x1b')
-- Unknown sequences go whole: bracketed paste marks, a mouse report, a kitty key.
eq_names({'a', 'b', 'c'}, 'a\x1b[200~b\x1b[<0;1;2Mc\x1b[97;5u')
-- A cut sequence at the end gives its keys; a broken byte is U+FFFD.
eq_names({'alt+[', '\u{fffd}'}, '\x1b[\xff')
eq_names({'alt+O'}, '\x1bO')
eq_names({'\u{fffd}', 'a'}, '\xe2\x82a')
-- A sequence that never ends is dropped after 32 bytes.
eq_names({'y'}, '\x1b[' + '1;'.repeat(20) + 'xy')

-- The fields of a key.
k := term.parse_keys('\x1b[1;5A')[0]
t.eq(term.KeyCode.up, k.code)
t.eq(true, k.ctrl)
t.eq(false, k.shift)
c := term.parse_keys('\x03')[0]
t.eq(term.KeyCode.char, c.code)
t.eq('c', c.char)
t.eq(true, c.ctrl)
t.eq(0, term.parse_keys('').len())

--cytest: pass
