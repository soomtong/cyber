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

-- Keys.

--| Why `raw` or a read of keys failed.
type KeyError error:
    --| stdin is not a terminal, as in a pipe or a file: it has no keys to read.
    case NotTerminal
    --| Reading stdin failed.
    case Read

--| A key that has no character, or `.char` for one that has.
type KeyCode enum:
    case char
    case enter
    case tab
    case backspace
    case escape
    case up
    case down
    case left
    case right
    case home
    case end
    case page_up
    case page_down
    case insert
    case delete
    case f1
    case f2
    case f3
    case f4
    case f5
    case f6
    case f7
    case f8
    case f9
    case f10
    case f11
    case f12

--| A key that was pressed. `char` is the character of a `.char` key as typed (`'A'` with Shift), or for a key with
--| Ctrl the letter (`'c'` for Ctrl-C). Terminals do not send Shift with a character, nor Ctrl with most keys that are
--| not letters.
type Key:
    code  KeyCode
    char  str  = ''
    ctrl  bool = false
    alt   bool = false
    shift bool = false

--| The key as one name, to `switch` on: `'a'`, `'A'`, `'space'`, `'enter'`, `'up'`, `'f5'`, with `ctrl+`, `alt+` and
--| `shift+` before it in this order, as `'ctrl+c'`, `'alt+x'`, `'shift+tab'` and `'ctrl+shift+up'`.
fn (&Key) name() -> str:
    var base str = ''
    if self.code == .char:
        base = if (self.char == ' ') 'space' else self.char
    else:
        full := '%{self.code}'
        base = full[full.index('.').? + 1..]
    var res str = ''
    if self.ctrl:
        res += 'ctrl+'
    if self.alt:
        res += 'alt+'
    if self.shift:
        res += 'shift+'
    return res + base

--| How `raw` sets the terminal.
type RawOptions:
    --| Whether Ctrl-C, Ctrl-Z and Ctrl-\ keep their signals: Ctrl-C ends the program, or reaches an `os.Trap`, and
    --| Ctrl-Z stops it until the shell continues it. Off, they come as the keys `'ctrl+c'`, `'ctrl+z'` and `'ctrl+\'`.
    signals bool = true

--| stdin in raw mode: each key comes as it is pressed, and the terminal does not show it. The terminal goes back as it
--| was when the value ends, and also when the program exits, panics or ends with a signal. See `raw`.
type Raw:
    with NoCopy
    -id  int
    -- Bytes read and not yet made into keys: the start of a sequence that is not whole yet.
    -buf []byte = {}
    -- The rest of a control sequence that was too long is left out, up to its final byte.
    -skipping bool = false

fn (&Raw) @deinit():
    os._raw_off(self.id)

--| Puts stdin in raw mode until the value ends, to read keys one at a time with `Raw.read`. `error.NotTerminal` when
--| stdin is not a terminal. Output keeps working as usual: `print` starts a new line. Values that are alive at once
--| share the mode of the first.
--| ```cy
--| keys := term.raw()!
--| while keys.read()! |key|:
--|     switch key.name():
--|         case 'up', 'k': move(-1)
--|         case 'down', 'j': move(1)
--|         case 'enter': break
--|         case 'q', 'escape': return
--|         else: pass
--| ```
fn raw() -> KeyError!Raw:
    return raw({})

--| `raw` with options, such as `{signals: false}` to read Ctrl-C as a key.
fn raw(opts RawOptions) -> KeyError!Raw:
    id := os._raw_on(opts.signals)
    if id == 0:
        return error.NotTerminal
    return Raw{id: id}

--| Waits for a key and returns it, or `none` at the end of the input. A lone Escape is told apart from the start of
--| a sequence by waiting 50 ms for more. In a fiber, the other fibers run while it waits for the first byte.
#[runs_script]
fn (&&Raw) read() -> KeyError!?Key:
    while true:
        while self.skipping and self.buf.len() > 0:
            c := self.buf[0]
            if c < 0x20 or c > 0x7e:
                self.skipping = false
                break
            self.buf = self.buf[1..]
            if c >= 0x40:
                self.skipping = false
        if self.buf.len() > 0:
            p := parse_one(str(self.buf), 0, false)
            if p.len > 0:
                self.buf = self.buf[p.len..]
                if p.open:
                    self.skipping = true
                if p.key |k|:
                    return k
                continue
            -- The start of a sequence: its rest comes at once, or it was a key of its own.
            if self.fill(EscapeWaitMs)! != 0:
                q := parse_one(str(self.buf), 0, true)
                self.buf = self.buf[q.len..]
                if q.key |k|:
                    return k
            continue
        if self.fill(-1)! == 1:
            return none
    return none

--| Waits for one key with the terminal in raw mode, and puts the terminal back: for "press any key" or a `y` or `n`
--| without Enter. `error.NotTerminal` when stdin is not a terminal.
#[runs_script]
fn read_key() -> KeyError!?Key:
    return read_key({})

--| `read_key` with options.
#[runs_script]
fn read_key(opts RawOptions) -> KeyError!?Key:
    var keys Raw = raw(opts)!
    return keys.read()

-const EscapeWaitMs = 50

-- Adds the bytes that stdin has to `buf`. Returns 0 when it added some, 1 at the end of the input and 3 when none came
-- within `wait_ms` (-1 waits as long as it takes).
#[runs_script]
-fn (&&Raw) fill(wait_ms int) -> KeyError!int:
    status := []int(1, 0)
    while true:
        got := os._raw_read(wait_ms, wait_ms < 0 and @in_fiber(), status)
        switch status[0]:
            case 0:
                self.buf.append(got.span())
                return 0
            case 1, 3:
                return status[0]
            case 2:
                @await_fd(0, 1)
            case 4:
                pass
            case 5:
                @fiber_sleep(10_000_000)
            else:
                return error.Read
    return 0

-- Menus.

-- The most items that `select` shows at once; the list scrolls past them.
-const SelectRows = 10

--| Asks to pick one of `items` and returns its index, or `none` when the user gives up (Escape, `q`, Ctrl-D, the end
--| of the input) or `items` is empty. At a terminal, the list is drawn on stderr, so that `$(cyber pick.cy)` takes
--| only what the program prints: the arrow keys, `j` and `k`, Tab, Home, End and the page keys move, and Enter picks.
--| Afterwards the list goes away and the line of `prompt` shows the choice. Ctrl-C clears the list and then sends
--| SIGINT to the program, which ends it unless an `os.Trap` catches it; then `select` returns `none`. On Windows, where
--| a process cannot send it to itself, the program ends with 130 even with a `Trap`. When stdin or stderr is not a
--| terminal, the items are listed with numbers and a line is read: the text of an item or a number from 1, and `none`
--| for another line.
--| ```cy
--| i := term.select('Deploy to?', {'staging', 'production'})! ?else return
--| ```
#[runs_script]
fn select(prompt str, items []str) -> KeyError!?int:
    if items.len() == 0:
        return none
    if !os.stdin().is_terminal() or !interactive(.stderr):
        return select_line(prompt, items)
    var stopped bool = false
    picked := select_keys(one_line(prompt), items, &&stopped)!
    if stopped:
        interrupt()
    return picked

-- The menu of `select` in raw mode. Sets `stopped` for Ctrl-C, after the list went away and the terminal came back.
#[runs_script]
-fn select_keys(prompt str, items []str, stopped &&bool) -> KeyError!?int:
    -- Without signals, so that Ctrl-C clears the list and shows the cursor before the program ends.
    var keys Raw = raw({signals: false})!
    n := items.len()
    var rows int = 24
    if size() |sz|:
        rows = sz.rows
    shown := min(min(n, max(rows - 2, 1)), SelectRows)
    var cur int = 0
    var top int = 0
    var drawn int = 0
    var picked ?int = none
    head := style('? ', {fg: .green}, .stderr) + style(truncate(prompt, max(width() - 3, 1)), {bold: true}, .stderr)
    err_write(hide_cursor() + head + '\n')
    while true:
        if cur < top:
            top = cur
        if cur >= top + shown:
            top = cur - shown + 1
        var out str = '\r' + cursor_up(drawn) + clear_below()
        w := max(width() - 3, 1)
        for top..top + shown |i|:
            text := truncate(one_line(items[i]), w)
            if i == cur:
                out += style('> ' + text, {fg: .cyan, bold: true}, .stderr) + '\n'
            else:
                out += '  ' + text + '\n'
        err_write(out)
        drawn = shown
        key := keys.read() !else |err|:
            err_write(show_cursor())
            return err
        k := key ?else break
        switch k.name():
            case 'up', 'k', 'ctrl+p', 'shift+tab':
                cur = (cur + n - 1) % n
            case 'down', 'j', 'ctrl+n', 'tab':
                cur = (cur + 1) % n
            case 'home':
                cur = 0
            case 'end':
                cur = n - 1
            case 'page_up':
                cur = max(cur - shown, 0)
            case 'page_down':
                cur = min(cur + shown, n - 1)
            case 'enter':
                picked = cur
                break
            case 'ctrl+c':
                stopped.* = true
                break
            case 'escape', 'q', 'ctrl+d':
                break
            else:
                pass
    -- The list goes away, and the line of the prompt keeps the choice.
    var last str = '\r' + cursor_up(drawn + 1) + clear_below() + head
    if picked |i|:
        last += ' ' + style(truncate(one_line(items[i]), max(width() - display_width(strip(head)) - 2, 1)), {fg: .cyan}, .stderr)
    err_write(last + '\n' + show_cursor())
    return picked

#[runs_script]
-fn select_line(prompt str, items []str) -> KeyError!?int:
    var out str = prompt + '\n'
    for 0..items.len() |i|:
        out += '  %{i + 1}) %{items[i]}\n'
    err_write(out + '[1-%{items.len()}]: ')
    line := os.read_line() !else return error.Read
    text := (line ?else return none).trim({' ', '\t'})
    for 0..items.len() |i|:
        if items[i] == text:
            return i
    if text.len() > 0 and text[0] >= '0' and text[0] <= '9':
        num := int.parse(text) !else return none
        if num >= 1 and num <= items.len():
            return num - 1
    return none

--| Asks a yes-or-no question and returns the answer: `y` or `n` without Enter at a terminal, where Enter and Escape
--| are no. See `confirm(prompt, default)`.
#[runs_script]
fn confirm(prompt str) -> KeyError!bool:
    return confirm(prompt, false)

--| Asks a yes-or-no question on stderr and returns the answer. At a terminal one key answers: `y` or `n`, and Enter
--| takes `default`; Escape, Ctrl-D and the end of the input are no. Ctrl-C ends the line and sends SIGINT, as in
--| `select`, and is no when an `os.Trap` catches it. When stdin or stderr is not a terminal, a line is read: `y` or
--| `yes` is true, `n` or `no` false, and another line or the end of the input `default`.
#[runs_script]
fn confirm(prompt str, default bool) -> KeyError!bool:
    hint := if (default) '[Y/n]' else '[y/N]'
    if !os.stdin().is_terminal() or !interactive(.stderr):
        err_write('%{prompt} %{hint} ')
        line := os.read_line() !else return error.Read
        switch (line ?else '').trim({' ', '\t'}).lower():
            case 'y', 'yes': return true
            case 'n', 'no': return false
            else: return default
    var stopped bool = false
    answer := confirm_key('%{one_line(prompt)} %{hint} ', default, &&stopped)!
    if stopped:
        interrupt()
    return answer

#[runs_script]
-fn confirm_key(line str, default bool, stopped &&bool) -> KeyError!bool:
    -- Raw mode comes first, so that a key typed while the prompt is written is not echoed.
    var keys Raw = raw({signals: false})!
    err_write(line)
    var answer bool = false
    while true:
        key := keys.read() !else |err|:
            err_write('\n')
            return err
        k := key ?else break
        switch k.name():
            case 'y', 'Y':
                answer = true
                break
            case 'n', 'N', 'escape', 'ctrl+d':
                break
            case 'ctrl+c':
                stopped.* = true
                break
            case 'enter':
                answer = default
                break
            else:
                pass
    err_write((if (answer) 'yes' else 'no') + '\n')
    return answer

-- Sends SIGINT to the program, as Ctrl-C would have, after a menu put the screen and the terminal back. Where it
-- cannot be sent (Windows), the program ends with 130.
-fn interrupt():
    os.send_signal(os.pid(), .interrupt) !else:
        os.exit(130)

-- A text for one line of a menu: control characters other than escape codes become spaces.
-fn one_line(s str) -> str:
    var buf []byte = {}
    for 0..s.len() |i|:
        c := s[i]
        buf.append(if ((c < 0x20 and c != 0x1b) or c == 0x7f) byte(' ') else c)
    return str(buf)

-- Writes to stderr, and leaves out what cannot be written.
-fn err_write(text str):
    _ = os.stderr().write(text) !else return

--| Reads the keys in bytes that a terminal sent, as `Raw.read` does: for a test, or for what came from an `os.Pty`.
--| A sequence that is not known is left out whole, and a sequence cut at the end gives its keys one by one.
fn parse_keys(bytes str) -> []Key:
    res := []Key{}
    i := 0
    while i < bytes.len():
        p := parse_one(bytes, i, true)
        if p.key |k|:
            res.append(k)
        i += p.len
    return res

-type Parsed:
    key ?Key
    -- The bytes taken, or 0 when the key is not whole yet and `final` is false.
    len int
    -- A control sequence too long to be a key was cut at the end: its rest is left out when it comes.
    open bool = false

-fn key(code KeyCode) -> Key:
    return Key{code: code}

-fn char_key(c str) -> Key:
    return Key{code: .char, char: c}

-fn ctrl_key(c str) -> Key:
    return Key{code: .char, char: c, ctrl: true}

-- The key at `s[i]`. `final` says that no more bytes come, so that a cut sequence is read as it is.
-fn parse_one(s str, i int, final bool) -> Parsed:
    b := s[i]
    if b == 0x1b:
        if i + 1 >= s.len():
            return if (final) Parsed{key: key(.escape), len: 1} else Parsed{key: none, len: 0}
        c := s[i + 1]
        if c == '[':
            return parse_csi(s, i, final)
        if c == 'O':
            if i + 2 >= s.len():
                if !final:
                    return Parsed{key: none, len: 0}
                var k Key = char_key('O')
                k.alt = true
                return Parsed{key: k, len: 2}
            x := s[i + 2]
            if x >= 0x40 and x <= 0x7e:
                return Parsed{key: ss3_key(x), len: 3}
            var k Key = char_key('O')
            k.alt = true
            return Parsed{key: k, len: 2}
        if c == 0x1b:
            -- `ESC ESC [ ...` is Alt and the key of the sequence, as rxvt sends it.
            if i + 2 >= s.len() and !final:
                return Parsed{key: none, len: 0}
            if i + 2 < s.len() and (s[i + 2] == '[' or s[i + 2] == 'O'):
                p := parse_one(s, i + 1, final)
                if p.len == 0:
                    return p
                if p.key |k|:
                    if k.code != .char:
                        var alt Key = k
                        alt.alt = true
                        return Parsed{key: alt, len: p.len + 1}
            return Parsed{key: key(.escape), len: 1}
        -- Alt and a key.
        p := parse_one(s, i + 1, final)
        if p.len == 0:
            return p
        if p.key |k|:
            var alt Key = k
            alt.alt = true
            return Parsed{key: alt, len: p.len + 1}
        return Parsed{key: none, len: p.len + 1}
    if b == '\r' or b == '\n':
        return Parsed{key: key(.enter), len: 1}
    if b == '\t':
        return Parsed{key: key(.tab), len: 1}
    if b == 0x7f or b == 0x08:
        return Parsed{key: key(.backspace), len: 1}
    if b == 0:
        return Parsed{key: ctrl_key(' '), len: 1}
    if b >= 1 and b <= 26:
        return Parsed{key: ctrl_key(str(byte('a' + b - 1))), len: 1}
    if b >= 28 and b <= 31:
        return Parsed{key: ctrl_key('\\]^_'[b - 28..b - 27]), len: 1}
    if b < 0x80:
        return Parsed{key: char_key(s[i..i + 1]), len: 1}
    -- A character of UTF-8.
    n := if (b >= 0xf0 and b < 0xf8) 4 else if (b >= 0xe0) 3 else if (b >= 0xc0) 2 else 1
    -- The lead byte and the continuation bytes after it, at most `n`.
    j := i + 1
    while j < i + n and j < s.len() and s[j] >= 0x80 and s[j] < 0xc0:
        j += 1
    if j == s.len() and j < i + n and !final:
        return Parsed{key: none, len: 0}
    ch := s[i..j]
    if j < i + n or n == 1 or !str.is_utf8(ch.span()):
        return Parsed{key: char_key('\u{fffd}'), len: j - i}
    return Parsed{key: char_key(ch), len: n}

-- The key of `ESC O x`, or `none`.
-fn ss3_key(x byte) -> ?Key:
    switch x:
        case 'A': return key(.up)
        case 'B': return key(.down)
        case 'C': return key(.right)
        case 'D': return key(.left)
        case 'H': return key(.home)
        case 'F': return key(.end)
        case 'P': return key(.f1)
        case 'Q': return key(.f2)
        case 'R': return key(.f3)
        case 'S': return key(.f4)
        else: return none

-- Past this many bytes, a control sequence is left out: it is not of a key.
-const CsiMax = 32

-- `ESC [ params final`. One longer than `CsiMax` is left out up to its final byte, and so is what came of it so far.
-fn parse_csi(s str, i int, final bool) -> Parsed:
    -- `ESC [ [ A` to `E`: F1 to F5 of the Linux console.
    if i + 2 < s.len() and s[i + 2] == '[':
        if i + 3 >= s.len():
            if !final:
                return Parsed{key: none, len: 0}
        else:
            f := s[i + 3]
            if f >= 'A' and f <= 'E':
                return Parsed{key: tilde_key(11 + int(f - 'A')), len: 4}
    j := i + 2
    while j < s.len():
        c := s[j]
        if c >= 0x40 and c <= 0x7e:
            if j - i >= CsiMax:
                return Parsed{key: none, len: j + 1 - i}
            return Parsed{key: csi_key(s[i + 2..j], c), len: j + 1 - i}
        if c < 0x20 or c > 0x3f:
            -- Not a control sequence: `ESC [` as Alt and `[`, and the rest as keys.
            var k Key = char_key('[')
            k.alt = true
            return Parsed{key: k, len: 2}
        j += 1
    if j - i >= CsiMax:
        return Parsed{key: none, len: j - i, open: true}
    if !final:
        return Parsed{key: none, len: 0}
    var k Key = char_key('[')
    k.alt = true
    return Parsed{key: k, len: 2}

-fn csi_key(params str, final byte) -> ?Key:
    nums := []int{}
    for params.split(';') |part|:
        n := int.parse(part) !else 0
        nums.append(n)
    var res ?Key = none
    switch final:
        case 'A': res = key(.up)
        case 'B': res = key(.down)
        case 'C': res = key(.right)
        case 'D': res = key(.left)
        case 'H': res = key(.home)
        case 'F': res = key(.end)
        case 'P': res = key(.f1)
        case 'Q': res = key(.f2)
        case 'R': res = key(.f3)
        case 'S': res = key(.f4)
        case 'Z':
            var k Key = key(.tab)
            k.shift = true
            return k
        case '~':
            if nums.len() == 0:
                return none
            res = tilde_key(nums[0])
        else:
            return none
    var k Key = res ?else return none
    -- A key with a letter as its final byte has no first number or 1: `ESC [ 24;80 R` is the report of a position,
    -- not F3.
    if final != '~' and nums.len() >= 1 and nums[0] > 1:
        return none
    -- `1;m`: the bits of m - 1 are Shift, Alt, Ctrl and Meta, which is read as Alt.
    if nums.len() >= 2 and nums[1] >= 2 and nums[1] <= 16:
        m := nums[1] - 1
        k.shift = m && 1 != 0
        k.alt = m && 2 != 0 or m && 8 != 0
        k.ctrl = m && 4 != 0
    return k

-fn tilde_key(n int) -> ?Key:
    switch n:
        case 1, 7: return key(.home)
        case 2: return key(.insert)
        case 3: return key(.delete)
        case 4, 8: return key(.end)
        case 5: return key(.page_up)
        case 6: return key(.page_down)
        case 11: return key(.f1)
        case 12: return key(.f2)
        case 13: return key(.f3)
        case 14: return key(.f4)
        case 15: return key(.f5)
        case 17: return key(.f6)
        case 18: return key(.f7)
        case 19: return key(.f8)
        case 20: return key(.f9)
        case 21: return key(.f10)
        case 23: return key(.f11)
        case 24: return key(.f12)
        else: return none
