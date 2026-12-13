use os

--| Colors and styles for text on a terminal, and the size of the terminal.
--| ```cy
--| use term
--|
--| print(term.red('error:') + ' no such file')
--| print(term.style('done', {fg=.green, bold=true}))
--| eprint(term.style('warning', {fg=.yellow}, .stderr))
--| line := '-'.repeat(term.width())
--| ```
--| A style is written only when the stream goes to a terminal that shows it, so the output of `cyber app.cy > out.txt`
--| or of a pipe has no escape codes. `NO_COLOR` (set and not empty) turns colors off and `FORCE_COLOR` (set, not
--| empty and not `0`) turns them on, as most command-line programs agree (no-color.org). Node's `util.styleText`,
--| Nim's `terminal`, Python's `shutil.get_terminal_size`.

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

--| How text looks. Each part that is set is turned on before the text and off after it, and turned on again after
--| a part inside that turns it off, so a styled part can sit in a line of another style: `blue('a ' + red('b') + ' c')`
--| has `c` in blue.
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

--| Whether `style` writes escape codes for the stream: `NO_COLOR` says no, then `FORCE_COLOR` says yes, then
--| `TERM=dumb` says no, and then it depends on whether the stream is a terminal that takes them. On Windows this
--| turns them on in the console when it can.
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

--| `text` in the style `s` when stdout shows colors (`color_enabled(.stdout)`), and as it is otherwise.
fn style(text str, s Style) -> str:
    return style(text, s, .stdout)

--| `text` in the style `s` when `stream` shows colors. Use `.stderr` for what goes to `eprint`.
fn style(text str, s Style, stream Stream) -> str:
    if !color_enabled(stream):
        return text
    return paint(text, s)

--| `text` in the style `s` with its escape codes always, as for a file that a terminal shows later.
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

-- `text` with `on_seq` again after each `ESC [ ... m` in it that turns off one of `offs` (`22;39;`), or resets all.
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

--| `text` in red on stdout, when it shows colors.
fn red(text str) -> str:
    return style(text, {fg=.red})

--| `text` in green on stdout, when it shows colors.
fn green(text str) -> str:
    return style(text, {fg=.green})

--| `text` in yellow on stdout, when it shows colors.
fn yellow(text str) -> str:
    return style(text, {fg=.yellow})

--| `text` in blue on stdout, when it shows colors.
fn blue(text str) -> str:
    return style(text, {fg=.blue})

--| `text` in gray on stdout, when it shows colors.
fn gray(text str) -> str:
    return style(text, {fg=.gray})

--| `text` in bold on stdout, when it shows colors.
fn bold(text str) -> str:
    return style(text, {bold=true})

--| `text` dimmed on stdout, when it shows colors.
fn dim(text str) -> str:
    return style(text, {dim=true})

--| `text` without its escape codes: the CSI sequences (`ESC [ ... m`, cursor moves), the OSC sequences
--| (`ESC ] ... BEL`, links and titles), the DCS, SOS, PM and APC strings, and the short ones (`ESC ( B`, `ESC 7`).
--| Node's `util.stripVTControlCharacters`. For the length of what a line shows, or text for a log file.
fn strip(text str) -> str:
    if text.index(byte(0x1b)) == none:
        return text
    var out []byte = {}
    i := 0
    while i < text.len():
        b := text[i]
        if b == 0x1b and i + 1 < text.len() and text[i + 1] == '[':
            -- Parameters and intermediates (0x20 to 0x3f), then one final byte from `@` to `~`. A sequence cut
            -- short by another byte ends there, and the byte stays.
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

--| The size of the terminal of stdout, or of stderr when stdout is not one. `COLUMNS` and `LINES` (whole numbers
--| over 0) come first, as in Python's `shutil.get_terminal_size`. `none` when neither stream is a terminal.
fn size() -> ?Size:
    cols, rows := env_int('COLUMNS'), env_int('LINES')
    if cols != none and rows != none:
        return Size{columns=cols.?, rows=rows.?}
    v := size_(0)
    if v == 0:
        v = size_(1)
    if v == 0:
        return none
    return Size{columns=cols ?else v >> 16, rows=rows ?else v && 0xffff}

--| The number of columns of the terminal, or 80 when there is none: for lines that fill the width.
fn width() -> int:
    s := size() ?else return env_int('COLUMNS') ?else 80
    return s.columns

-fn env_int(name str) -> ?int:
    v := os.get_env(name) ?else return none
    n := int.parse(v) !else return none
    return if (n > 0) n else none
