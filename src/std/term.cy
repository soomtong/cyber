use os

--| Styles text for a terminal with colors, bold and the like, and tells the size of the terminal.
--| ```cy
--| use term
--|
--| print(term.red('error:') + ' no such file')
--| print(term.style('done', {fg: .green, bold: true}))
--| eprint(term.style('warning', {fg: .yellow}, .stderr))
--| line := '-'.repeat(term.width())
--| ```
--| A style is written only when the stream goes to a terminal that shows it, so the output of `cyber app.cy > out.txt`
--| or of a pipe has no escape codes. `NO_COLOR` (set and not empty) turns colors off, and `FORCE_COLOR` (set, not
--| empty and not `0`) turns them on, as most command-line programs agree (no-color.org).
--|
--| The module is like Node's `util.styleText`, Nim's `terminal` and Python's `shutil.get_terminal_size`.

--| A standard stream.
type Stream enum:
    case stdout
    case stderr

--| The colors that every terminal shows. `gray` is the bright black of the terminal.
type Color enum:
    case black
    case red
    case green
    case yellow
    case blue
    case magenta
    case cyan
    case white
    case gray

--| How text looks. Each part that is set is turned on before the text and turned off after it.
--|
--| Styled text can sit inside text of another style: `blue('a ' + red('b') + ' c')` has `c` in blue. When the inner
--| text turns a part off, the outer style is turned on again after it.
type Style:
    fg        ?Color = none
    bg        ?Color = none
    bold      bool = false
    dim       bool = false
    italic    bool = false
    underline bool = false

--| The size of a terminal, in characters.
type Size:
    columns int
    rows    int

#[bind] -fn ansi_(stream int) -> bool
#[bind] -fn size_(stream int) -> int
#[bind] -fn display_width_(text str) -> int

--| Returns whether `style` writes escape codes for the stream. The first of these that applies decides:
--| - `NO_COLOR` says no.
--| - `FORCE_COLOR` says yes.
--| - `TERM=dumb` says no.
--| - Otherwise it is yes when the stream is a terminal that takes escape codes. On Windows this check turns them on in
--|   the console when it can.
fn color_enabled(stream Stream) -> bool:
    if os.get_env('NO_COLOR') |v|:
        if v.len() > 0:
            return false
    if os.get_env('FORCE_COLOR') |v|:
        if v.len() > 0 and v != '0':
            return true
    if os.get_env('TERM') == 'dumb':
        return false
    return ansi_(int(stream))

--| Returns `text` in the style `s` when stdout shows colors (`color_enabled(.stdout)`), and unchanged otherwise.
fn style(text str, s Style) -> str:
    return style(text, s, .stdout)

--| Returns `text` in the style `s` when `stream` shows colors, and unchanged otherwise. Use `.stderr` for text that
--| goes to `eprint`.
fn style(text str, s Style, stream Stream) -> str:
    if !color_enabled(stream):
        return text
    return paint(text, s)

--| Returns `text` in the style `s`, always with the escape codes. Use it for a file that a terminal shows later, for
--| example.
fn paint(text str, s Style) -> str:
    on, off := '', ''
    if s.bold:
        on, off = on + '1;', '22;' + off
    if s.dim:
        on, off = on + '2;', '22;' + off
    if s.italic:
        on, off = on + '3;', '23;' + off
    if s.underline:
        on, off = on + '4;', '24;' + off
    if s.fg |c|:
        on, off = on + str(color_code(c, 30)) + ';', '39;' + off
    if s.bg |c|:
        on, off = on + str(color_code(c, 40)) + ';', '49;' + off
    if on.len() == 0:
        return text
    on_seq := '\x1b[' + on[0..on.len() - 1] + 'm'
    return on_seq + reopen(text, on_seq, off) + '\x1b[' + off[0..off.len() - 1] + 'm'

-- Returns `text` with `on_seq` written again after each `ESC [ ... m` in it that turns off one of the codes in `offs`
-- (`22;39;`) or resets everything.
-fn reopen(text str, on_seq str, offs str) -> str:
    if text.index(byte(0x1b)) == none:
        return text
    res := ''
    start := 0
    i := 0
    while i + 1 < text.len():
        if text[i] != 0x1b or text[i + 1] != '[':
            i += 1
            continue
        j := i + 2
        while j < text.len() and ((text[j] >= '0' and text[j] <= '9') or text[j] == ';'):
            j += 1
        if j >= text.len() or text[j] != 'm':
            i = j
            continue
        params := text[i + 2..j]
        turns_off := params.len() == 0
        for params.split(';') |p|:
            if p == '0' or (p.len() > 0 and offs.split(';').contains(p)):
                turns_off = true
        if turns_off:
            res += text[start..j + 1] + on_seq
            start = j + 1
        i = j + 1
    return res + text[start..]

-fn color_code(c Color, base int) -> int:
    return if (c == .gray) base + 60 else base + int(c)

--| Returns `text` in red when stdout shows colors, and unchanged otherwise.
fn red(text str) -> str:
    return style(text, {fg: .red})

--| Returns `text` in green when stdout shows colors, and unchanged otherwise.
fn green(text str) -> str:
    return style(text, {fg: .green})

--| Returns `text` in yellow when stdout shows colors, and unchanged otherwise.
fn yellow(text str) -> str:
    return style(text, {fg: .yellow})

--| Returns `text` in blue when stdout shows colors, and unchanged otherwise.
fn blue(text str) -> str:
    return style(text, {fg: .blue})

--| Returns `text` in gray when stdout shows colors, and unchanged otherwise.
fn gray(text str) -> str:
    return style(text, {fg: .gray})

--| Returns `text` in bold when stdout shows colors, and unchanged otherwise.
fn bold(text str) -> str:
    return style(text, {bold: true})

--| Returns `text` dimmed when stdout shows colors, and unchanged otherwise.
fn dim(text str) -> str:
    return style(text, {dim: true})

--| Returns `text` without its escape codes. Use it for the length of what a line shows, or for text in a log file. It
--| removes:
--| - the CSI sequences (`ESC [ ... m`, cursor moves)
--| - the OSC sequences (`ESC ] ... BEL`, links and titles)
--| - the DCS, SOS, PM and APC strings
--| - the short sequences (`ESC ( B`, `ESC 7`)
--|
--| It is like Node's `util.stripVTControlCharacters`.
fn strip(text str) -> str:
    if text.index(byte(0x1b)) == none:
        return text
    var out []byte = {}
    i := 0
    while i < text.len():
        b := text[i]
        if b == 0x1b and i + 1 < text.len() and text[i + 1] == '[':
            -- Parameters and intermediates (0x20 to 0x3f), then one final byte from `@` to `~`. When another byte cuts
            -- the sequence short, the sequence ends there and that byte stays in the text.
            i += 2
            while i < text.len() and text[i] >= 0x20 and text[i] <= 0x3f:
                i += 1
            if i < text.len() and text[i] >= 0x40 and text[i] <= 0x7e:
                i += 1
            continue
        if b == 0x1b and i + 1 < text.len() and (text[i + 1] == ']' or text[i + 1] == 'P' or text[i + 1] == 'X' or
                text[i + 1] == '^' or text[i + 1] == '_'):
            -- A string up to BEL or ESC `\`.
            i += 2
            while i < text.len():
                if text[i] == 0x07:
                    i += 1
                    break
                if text[i] == 0x1b and i + 1 < text.len() and text[i + 1] == '\\':
                    i += 2
                    break
                i += 1
            continue
        if b == 0x1b and i + 1 < text.len() and text[i + 1] >= 0x20 and text[i + 1] <= 0x7e:
            -- ESC, intermediates from 0x20 to 0x2f, then a final byte: `ESC ( B`, `ESC 7`, `ESC M`.
            j := i + 1
            while j < text.len() and text[j] >= 0x20 and text[j] <= 0x2f:
                j += 1
            if j < text.len() and text[j] >= 0x30 and text[j] <= 0x7e:
                i = j + 1
                continue
        out += b
        i += 1
    return str.from_utf8(out) !else text

--| Returns the number of columns that `text` takes in a terminal, for text that lines up in columns. `str.count()`
--| counts code points, which is wrong for wide characters:
--| - A wide or fullwidth character (East Asian Width `W` or `F`: Hangul, CJK, most emoji) takes 2.
--| - A combining mark, a format character such as a zero-width space, a control character, a line or paragraph
--|   separator, and a Hangul vowel or final consonant that joins the syllable before it (the decomposed form of macOS
--|   file names) take 0. The soft hyphen and the signs that go before digits (U+0600 to U+0605) show, and take 1.
--| - A skin tone (U+1F3FB to U+1F3FF) after a wide character takes 0. The variation selector 16 (U+FE0F) asks for the
--|   emoji form of the character of 1 column before it, which takes 2 (`'1\u{fe0f}\u{20e3}'` is 2).
--| - An escape sequence, as `strip` removes it, takes 0, so styled text measures as it shows.
--| - Any other character takes 1, and so does a byte that is not valid UTF-8.
--|
--| An emoji sequence joined with ZWJ counts each of its emoji. The data is Unicode 18.0.0. It is like Rust's
--| `unicode-width` and Python's `wcwidth`.
--| ```cy
--| print(term.display_width('abc'))     --> 3
--| print(term.display_width('한글'))    --> 4
--| print(term.display_width(term.red('ok'))) --> 2
--| ```
fn display_width(text str) -> int:
    return display_width_(text)

--| Returns the size of the terminal of stdout, or of stderr when stdout is not a terminal. The environment variables
--| `COLUMNS` and `LINES` (whole numbers over 0) come first, as in Python's `shutil.get_terminal_size`. When neither
--| stream is a terminal, the result is `none` unless both variables are set.
fn size() -> ?Size:
    cols, rows := env_int('COLUMNS'), env_int('LINES')
    if cols != none and rows != none:
        return Size{columns: cols.?, rows: rows.?}
    v := size_(0)
    if v == 0:
        v = size_(1)
    if v == 0:
        return none
    return Size{columns: cols ?else v >> 16, rows: rows ?else v && 0xffff}

--| Returns the number of columns of the terminal, for lines that fill the width. Without a terminal it is `COLUMNS`, or
--| 80 when that is not a whole number over 0.
fn width() -> int:
    s := size() ?else return env_int('COLUMNS') ?else 80
    return s.columns

-fn env_int(name str) -> ?int:
    v := os.get_env(name) ?else return none
    n := int.parse(v) !else return none
    return if (n > 0) n else none
