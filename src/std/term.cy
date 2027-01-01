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
--| `wrap`, `slice` and `truncate` fit text to columns and keep its styles, `table` lines up rows, and `progress` draws
--| a progress bar on stderr. The functions that move the cursor return escape codes to print.
--|
--| The module is like Node's `util.styleText` and `console.table`, Bun's `wrapAnsi` and `sliceAnsi`, Nim's
--| `terminal`, and Python's `shutil.get_terminal_size` and `textwrap`.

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
#[bind] -fn cell_(text str, i int) -> int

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
    -- Only ASCII bytes were left out, so the text is as valid UTF-8 as it was.
    return str(out)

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

--| Returns whether `stream` is a terminal that takes escape codes, to move the cursor or redraw a line. `NO_COLOR` and
--| `FORCE_COLOR` do not change it, but `TERM=dumb` says no.
fn interactive(stream Stream) -> bool:
    if os.get_env('TERM') == 'dumb':
        return false
    return ansi_(int(stream))

--| The escape code that moves the cursor up `n` lines, or `''` for `n` under 1. Print it only when `interactive` says
--| so.
fn cursor_up(n int) -> str:
    return if (n > 0) '\x1b[%{n}A' else ''

--| The escape code that moves the cursor down `n` lines, or `''` for `n` under 1.
fn cursor_down(n int) -> str:
    return if (n > 0) '\x1b[%{n}B' else ''

--| The escape code that moves the cursor to the column `col` of its line, from 0.
fn cursor_column(col int) -> str:
    return '\x1b[%{max(col, 0) + 1}G'

--| The escape codes that clear the line of the cursor and move the cursor to its start, to draw the line again.
fn clear_line() -> str:
    return '\r\x1b[2K'

--| The escape code that clears from the cursor to the end of the screen.
fn clear_below() -> str:
    return '\x1b[J'

--| The escape code that hides the cursor. Show it again with `show_cursor` before the program ends.
fn hide_cursor() -> str:
    return '\x1b[?25l'

--| The escape code that shows the cursor.
fn show_cursor() -> str:
    return '\x1b[?25h'

-- The style that the `ESC [ ... m` sequences so far turn on, to open it again on another line.
-type Sgr:
    fg     str = ''
    bg     str = ''
    -- The color of underlines (58).
    ul     str = ''
    weight str = ''
    italic bool = false
    under  str = ''
    -- Other codes that stay on until their own off code or a reset, such as 7 (inverse) and 9 (strike). Each is kept
    -- once.
    other  []str = {}

-- The off code of each code in `other`.
-fn sgr_off(code str) -> str:
    switch code:
        case '5', '6': return '25'
        case '7': return '27'
        case '8': return '28'
        case '9': return '29'
        case '53': return '55'
        else: return ''

-- Applies the sequence `seq` when it is an `ESC [ ... m`.
fn (&&Sgr) apply(seq str):
    if seq.len() < 3 or seq[1] != '[' or seq[seq.len() - 1] != 'm':
        return
    params := seq[2..seq.len() - 1].split(';')
    i := 0
    while i < params.len():
        p := params[i]
        i += 1
        if p == '' or p == '0':
            self.* = {}
        else p == '1' or p == '2':
            self.weight = if (self.weight.len() > 0 and self.weight != p) '1;2' else p
        else p == '22':
            self.weight = ''
        else p == '3':
            self.italic = true
        else p == '23':
            self.italic = false
        else p == '4' or p.starts_with('4:'):
            -- `4:0` turns underlines off, and `4:3` is a curly one.
            self.under = if (p == '4:0') '' else p
        else p == '24':
            self.under = ''
        else p == '39':
            self.fg = ''
        else p == '49':
            self.bg = ''
        else p == '59':
            self.ul = ''
        else p == '38' or p == '48' or p == '58':
            -- `38;5;n` and `38;2;r;g;b`.
            n := if (i < params.len() and params[i] == '5') 2 else if (i < params.len() and params[i] == '2') 4 else 0
            n = min(n, params.len() - i)
            code := p
            for 0..n |k|:
                code = code + ';' + params[i + k]
            i += n
            self.set_color(p, code)
        else p.starts_with('38:') or p.starts_with('48:') or p.starts_with('58:'):
            self.set_color(p[0..2], p)
        else:
            c := int.parse(p) !else -1
            if (c >= 30 and c <= 37) or (c >= 90 and c <= 97):
                self.fg = p
            else (c >= 40 and c <= 47) or (c >= 100 and c <= 107):
                self.bg = p
            else p == '25' or p == '27' or p == '28' or p == '29' or p == '55':
                var kept []str = {}
                for self.other |o|:
                    if sgr_off(o) != p:
                        kept += o
                self.other = kept
            else !self.other.contains(p):
                self.other += p

fn (&&Sgr) set_color(which str, code str):
    if which == '38':
        self.fg = code
    else which == '48':
        self.bg = code
    else:
        self.ul = code

-- The sequence that turns the style on, or `''`.
fn (&Sgr) seq() -> str:
    codes := ''
    for self.other |o|:
        codes = codes + o + ';'
    if self.weight.len() > 0:
        codes = codes + self.weight + ';'
    if self.italic:
        codes = codes + '3;'
    if self.under.len() > 0:
        codes = codes + self.under + ';'
    if self.fg.len() > 0:
        codes = codes + self.fg + ';'
    if self.bg.len() > 0:
        codes = codes + self.bg + ';'
    if self.ul.len() > 0:
        codes = codes + self.ul + ';'
    if codes.len() == 0:
        return ''
    return '\x1b[' + codes[0..codes.len() - 1] + 'm'

-- Whether an escape is cut short: an `ESC` alone, a CSI without its final byte, or a string without its end. Such a
-- piece is left out, so that it does not take the text after it.
-fn broken_escape(part str) -> bool:
    if part.len() < 2:
        return true
    last := part[part.len() - 1]
    if part[1] == '[':
        return part.len() < 3 or last < 0x40 or last > 0x7e
    if part[1] == ']' or part[1] == 'P' or part[1] == 'X' or part[1] == '^' or part[1] == '_':
        return last != 0x07 and !(last == '\\' and part[part.len() - 2] == 0x1b)
    return false

-- The reset at the end of a line or a piece when a style is on.
fn (&Sgr) close() -> str:
    return if (self.seq().len() > 0) '\x1b[0m' else ''

--| Returns `text` with line breaks added so that no line takes more than `width` columns (`display_width`). Lines
--| break at spaces, and a word wider than `width` breaks where it must. The space at a break is left out, and so are
--| spaces at the end of a line and spaces at the start that do not fit with the first word. The line breaks of `text`
--| stay. A style that goes on past a break is turned off at the end of the line and on again at the start of the
--| next, so each line shows right alone, as in Bun's `wrapAnsi`. A link (OSC 8) is not opened again. A wide character
--| takes its line alone when `width` is 1. `width` under 1 panics.
--| ```cy
--| print(term.wrap('The quick brown fox jumps', 10))
--| --> The quick
--| --> brown fox
--| --> jumps
--| ```
fn wrap(text str, width int) -> str:
    if width < 1:
        panic('Expected a width of at least 1, found %{width}.')
    var st Sgr = {}
    res := ''
    for text.split('\n') |i, line|:
        if i > 0:
            res += '\n'
        res += wrap_line(line, width, &&st)
    return res

-fn wrap_line(line str, width int, st &&Sgr) -> str:
    res := ''
    line_w := 0
    shown := false
    spaces := 0
    word := ''
    word_w := 0
    i := 0
    n := line.len()
    while i <= n:
        at_space := i < n and line[i] == ' '
        if i == n or at_space:
            if word.len() > 0:
                if word_w == 0:
                    -- Only escapes and zero-width characters: no break for them, and the spaces wait for a word.
                    res += emit_word(word, width, st, &&line_w)
                    word = ''
                else:
                    if line_w + spaces + word_w <= width:
                        res += ' '.repeat(spaces)
                        line_w += spaces
                    else line_w > 0:
                        res += st.close() + '\n' + st.seq()
                        line_w = 0
                    -- Spaces at the start of a line that do not fit with the word are left out.
                    res += emit_word(word, width, st, &&line_w)
                    shown = true
                    word, word_w, spaces = '', 0, 0
            if i == n:
                break
            spaces += 1
            i += 1
            continue
        c := cell_(line, i)
        end := c >> 2
        if (c && 3) != 3:
            word_w += c && 3
        word += line[i..end]
        i = end
    if !shown and spaces > 0 and line_w == 0:
        -- A line of only spaces.
        res += ' '.repeat(min(spaces, width))
    return res

-- Writes a word, breaking it where it passes `width`, and applies its styles to `st`.
-fn emit_word(word str, width int, st &&Sgr, line_w &&int) -> str:
    res := ''
    i := 0
    while i < word.len():
        c := cell_(word, i)
        end := c >> 2
        part := word[i..end]
        if (c && 3) == 3:
            if !broken_escape(part):
                st.apply(part)
                res += part
        else:
            w := c && 3
            if w > 0 and line_w.* + w > width and line_w.* > 0:
                res += st.close() + '\n' + st.seq()
                line_w.* = 0
            res += part
            line_w.* += w
        i = end
    return res

--| Returns the columns from `start` up to `end` of `text`, counted as `display_width` counts them, with the styles that
--| are on there: `term.slice(term.red('hello'), 1, 3)` is `el` in red. A wide character that the edge cuts becomes
--| spaces, so the result takes `end - start` columns when `text` is long enough. It is like Bun's `sliceAnsi`.
fn slice(text str, start int, end int) -> str:
    return slice_cols(text, start, end, true)

-- `slice`. Without `pad`, a wide character that an edge cuts is left out.
-fn slice_cols(text str, start int, end int, pad bool) -> str:
    if start >= end:
        return ''
    var st Sgr = {}
    res := ''
    opened := false
    col := 0
    i := 0
    n := text.len()
    while i < n and col <= end:
        c := cell_(text, i)
        stop := c >> 2
        part := text[i..stop]
        i = stop
        if (c && 3) == 3:
            if col >= end:
                break
            if broken_escape(part):
                continue
            st.apply(part)
            if opened:
                res += part
            continue
        w := c && 3
        if col + w <= start or col >= end:
            if col >= end and w > 0:
                break
            col += w
            continue
        if !opened:
            res += st.seq()
            opened = true
        if col < start:
            -- A wide character that starts before `start`.
            if pad:
                res += ' '.repeat(min(col + w, end) - start)
        else col + w > end:
            if pad:
                res += ' '.repeat(end - col)
        else:
            res += part
        col += w
    if opened:
        res += st.close()
    return res

--| Returns `text` cut to `width` columns with `…` at the end when it is wider, with its styles kept. Use it for a
--| file name or a message that must fit on one line. A wide character that does not fit is left out, so the result
--| may take one column less.
fn truncate(text str, width int) -> str:
    return truncate(text, width, '…')

--| Returns `text` cut to `width` columns with `tail` at the end when it is wider.
fn truncate(text str, width int, tail str) -> str:
    if display_width(text) <= width:
        return text
    tail_w := display_width(tail)
    if width <= tail_w:
        return slice_cols(tail, 0, max(width, 0), false)
    return slice_cols(text, 0, width - tail_w, false) + tail

--| How a column of `table` lines up its cells.
type Align enum:
    case left
    case right
    case center

--| The options of `table`.
type TableOptions:
    --| The first row is the header, with a line under it.
    header bool = true
    --| How each column lines up. A column past the end of the list is `.left`.
    align  []Align = {}
    --| Box lines around the cells, as Node's `console.table` draws them.
    border bool = false

--| Returns `rows` lined up in columns, with the first row as the header: text to `print`, or to check in a test. The
--| width of a column is that of its widest cell (`display_width`), so wide characters and styles line up too. A row
--| with fewer cells gets empty ones. A cell should be one line.
--| ```cy
--| print(term.table({{'name', 'size'}, {'a.txt', '12'}, {'notes.md', '3400'}}, {align: {.left, .right}}))
--| --> name      size
--| --> --------  ----
--| --> a.txt       12
--| --> notes.md  3400
--| ```
fn table(rows [][]str) -> str:
    return table(rows, {})

fn table(rows [][]str, opts TableOptions) -> str:
    ncols := 0
    for rows |row|:
        ncols = max(ncols, row.len())
    if ncols == 0:
        return ''
    var widths []int = {}
    for 0..ncols:
        widths += 0
    for rows |row|:
        for row |j, cell|:
            widths[j] = max(widths[j], display_width(cell))
    var lines []str = {}
    if opts.border:
        lines += border_line(widths[..], '┌', '┬', '┐')
    for rows |ri, row|:
        var cells []str = {}
        for 0..ncols |j|:
            cell := if (j < row.len()) row[j] else ''
            a := if (j < opts.align.len()) opts.align[j] else Align.left
            cells += pad(cell, widths[j], a, !opts.border and j == ncols - 1)
        if opts.border:
            lines += '│ ' + cells.join(' │ ') + ' │'
        else:
            lines += cells.join('  ').trim_right(' ')
        if ri == 0 and opts.header and rows.len() > 0:
            if opts.border:
                lines += border_line(widths[..], '├', '┼', '┤')
            else:
                var rules []str = {}
                for widths |w|:
                    rules += '-'.repeat(w)
                lines += rules.join('  ').trim_right(' ')
    if opts.border:
        lines += border_line(widths[..], '└', '┴', '┘')
    return lines.join('\n')

-fn border_line(widths [&]int, left str, mid str, right str) -> str:
    var parts []str = {}
    for widths |w|:
        parts += '─'.repeat(w + 2)
    return left + parts.join(mid) + right

-- `cell` padded with spaces to `width` columns. The last column of a table without a border is not padded on the
-- right.
-fn pad(cell str, width int, a Align, last bool) -> str:
    gap := width - display_width(cell)
    if gap <= 0:
        return cell
    switch a:
        case .left:
            return if (last) cell else cell + ' '.repeat(gap)
        case .right:
            return ' '.repeat(gap) + cell
        case .center:
            left := gap / 2
            return ' '.repeat(left) + cell + (if (last) '' else ' '.repeat(gap - left))

--| A progress bar on one line of stderr. Make one with `progress`.
type Progress:
    -total int
    -done  int = 0
    -label str
    -- Whether to draw: stderr is a terminal that takes escape codes.
    -shown bool
    -last  str = ''

--| Returns a progress bar for `total` steps, drawn on stderr as `label [████░░░░] 40% 4/10`. It draws only when stderr
--| is a terminal (`interactive(.stderr)`), so a log or a pipe gets nothing. A `total` of 0 or less shows the count
--| alone. Call `add` or `set` as the work goes on, and `finish` at the end:
--| ```cy
--| bar := term.progress(files.len(), 'copying')
--| for files |f|:
--|     copy(f)!
--|     bar.add(1)
--| bar.finish()
--| ```
--| The line is drawn again only when it changes. Do not print to stderr between the updates; print to stdout, or
--| call `finish` first.
fn progress(total int, label str) -> Progress:
    return Progress{total: total, label: label, shown: interactive(.stderr)}

--| Adds `n` steps and draws the bar again when it changes.
fn (&&Progress) add(n int):
    self.set(self.done + n)

--| Sets the steps that are done and draws the bar again when it changes.
fn (&&Progress) set(done int):
    self.done = max(done, 0)
    if !self.shown:
        return
    -- One column less than the terminal, so that the line does not wrap at its last column; read again for each draw,
    -- as the terminal may change size.
    line := self.line(width() - 1)
    if line == self.last:
        return
    self.last = line
    f := os.stderr()
    _ = f.write(clear_line() + line) !else return

--| Draws the bar one last time and ends its line. Nothing is written when stderr is not a terminal.
fn (&&Progress) finish():
    if !self.shown:
        return
    f := os.stderr()
    _ = f.write(clear_line() + self.line(width() - 1) + '\n') !else return
    self.shown = false

--| The steps that are done.
fn (&Progress) count() -> int:
    return self.done

--| The line that the bar draws in `width` columns: `label [████░░░░] 40% 4/10`. Use it to draw the bar somewhere
--| else, or to test it.
fn (&Progress) line(width int) -> str:
    head := if (self.label.len() > 0) self.label + ' ' else ''
    if self.total <= 0:
        return truncate(head + str(self.done), width)
    done := min(self.done, self.total)
    pct := done * 100 / self.total
    tail := ' %{pct}% %{done}/%{self.total}'
    bar_w := width - display_width(head) - display_width(tail) - 2
    if bar_w < 5:
        return truncate(head + tail.trim_left(' '), width)
    filled := done * bar_w / self.total
    return head + '[' + '█'.repeat(filled) + '░'.repeat(bar_w - filled) + ']' + tail
