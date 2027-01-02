# term

Colors and styles for terminal output, the size of the terminal, and the number of columns that text takes. It does
not move the cursor or read single keys. To read a line or a password, use [os](os.md).

```cy
use term
use test

line := term.green('ok') + ' build'
test.eq('ok build', term.strip(line))
test.assert(term.width() > 0)
```

## API

| Name | What it does |
| --- | --- |
| `red(s)`, `green`, `yellow`, `blue`, `gray`, `bold`, `dim` | `s` in that style, if stdout shows colors. |
| `style(s, style)`, `style(s, style, .stderr)` | Any combination: `{fg: .cyan, bg: .black, bold: true}`. |
| `paint(s, style)` | Like `style`, but always writes the codes. |
| `strip(s)` | `s` without escape codes. |
| `color_enabled(stream)` | Whether `style` writes codes for `.stdout` or `.stderr`. |
| `display_width(s)` | The columns that `s` takes, for aligned tables. |
| `width()`, `size()` | The columns (80 without a terminal), or `?Size`. |
| `wrap(s, width)` | `s` with line breaks so that no line is wider; styles open again on each line. |
| `slice(s, start, end)`, `truncate(s, width)` | Columns of `s`, or `s` cut with `…`, with its styles. |
| `table(rows)`, `table(rows, {align, header, border})` | Rows lined up in columns, as text. |
| `progress(total, label)` | A progress bar on stderr: `add(n)`, `set(n)`, `finish()`, `line(width)`. |
| `interactive(stream)` | Whether the stream is a terminal that takes escape codes. |
| `clear_line()`, `cursor_up(n)`, `hide_cursor()` ... | Escape codes to move the cursor and clear. |
| `select(prompt, items)` | The index of the item picked with the arrow keys and Enter, or `none`. |
| `confirm(prompt)`, `confirm(prompt, default)` | Yes or no, by one key. |
| `raw()`, `raw({signals: false})` | stdin in raw mode until the value ends: `read()` gives each `?Key`. |
| `read_key()` | One key, with raw mode only for it. |
| `Key` | `code`, `char`, `ctrl`, `alt`, `shift`, and `name()` as `'ctrl+c'` or `'up'`. |
| `parse_keys(bytes)` | The keys in bytes that a terminal sent. |

`cyber doc --api term` prints every signature.

## Gotchas

`red`, `bold` and the others decide by stdout. For `eprint`, call `style(s, st, .stderr)`. Otherwise `2> log` can get
escape codes, or an error message at a terminal loses its color when stdout goes to a pipe.

The decision is about stdout, not about where the string goes. A styled string that you write to a file while stdout is
a terminal keeps its codes. Use `strip` for files.

`NO_COLOR` turns colors off and wins over `FORCE_COLOR`, which in turn wins over `TERM=dumb`. A test
that compares colored output must not depend on the terminal: compare with `strip`, or use `paint`.

```cy
use term
use test

painted := term.paint('x', {fg: .red})
test.eq('\x1b[31mx\x1b[39m', painted)
test.eq('x', term.strip(painted))
test.eq(1, term.display_width(painted))
```

`str.len()` counts bytes, so it cannot pad a column, and wide characters such as Hangul take 2 columns. Use
`display_width`. A tab or another control character counts as 0.

```cy
use term
use test

test.eq(6, '한글'.len())
test.eq(4, term.display_width('한글'))
test.eq(2, term.display_width('a\tb'))
```

`wrap` and `table` count a tab as 0 columns too. Replace tabs with spaces first, as `s.replace('\t', '    ')`.

`slice` fills the columns of a wide character that an edge cuts with spaces, so the result keeps its width;
`truncate` leaves the character out, and may be one column narrower.

```cy
use term
use test

test.eq(' b', term.slice('a한b', 2, 4))
test.eq('a…', term.truncate('a한글', 3))
```

A `Progress` redraws its line with `\r`. Something else written to stderr between its updates breaks the line;
call `finish` first.

`size()` is `none` when neither stdout nor stderr is a terminal, as under `cron`, unless `COLUMNS` and `LINES` are
both set. `width()` then returns `COLUMNS` or 80.

## Keys

```cy
use term
use test

keys := term.parse_keys('\x1b[Aq\x03\x1b[1;5C')
test.eq('up', keys[0].name())
test.eq('q', keys[1].name())
test.eq('ctrl+c', keys[2].name())
test.eq('ctrl+right', keys[3].name())
```

`term.raw()!` gives a `Raw` value, and stdin stays in raw mode while it lives: `while keys.read()! |key|:`. It goes
back when the value ends, when the program calls `os.exit` or panics, and after Ctrl-C. Ctrl-Z stops the program with
the terminal as it was, and raw mode comes back when the shell continues it. `select` and `confirm` draw on stderr and
read a line when stdin is not a terminal. `raw` and `read_key` give `error.NotTerminal` there.

Ctrl-C is not a key by default: it ends the program, or reaches an `os.Trap`. `raw({signals: false})` reads Ctrl-C,
Ctrl-Z and Ctrl-\ as keys; then a loop must end on one of them. A lone Escape is a key after 50 ms without more bytes,
so a fast `Esc` then `[A` reads as Up, as in other programs. Terminals do not send Shift with a character, nor Ctrl
with most keys that are not letters: `'A'` is Shift-A, and Ctrl-1 comes as `'1'`. A mouse, a change of the size and
a paste come as sequences that `read` leaves out.

Ctrl-C in `select` or `confirm` clears the menu and shows the cursor, and then sends SIGINT to the program, which
ends it unless an `os.Trap` catches it. On Windows a process cannot send SIGINT to itself, so the program
ends with 130 there even with a `Trap`. A panic while `select` runs leaves the cursor hidden; `term.show_cursor()`
shows it again.

## Real programs

- [col_stats.cy](../../examples/col_stats.cy): aligns a table with `display_width` and draws a histogram as wide as
  the terminal.
- [text_diff.cy](../../examples/text_diff.cy): colors a diff, and stays plain in a pipe.

From [examples/col_stats.cy](../../examples/col_stats.cy):
```cy
    widths := []int(rows[0].len(), 0)
    for shown |row|:
        for row |i, cell|:
            widths[i] = max(widths[i], term.display_width(cell))
```

From [examples/col_stats.cy](../../examples/col_stats.cy):
```cy
    for shown |row|:
        cells := []str{}
        for row |i, cell|:
            -- Hangul and CJK take two columns each, so the padding goes by the columns, not the code points.
            pad := ' '.repeat(widths[i] - term.display_width(cell))
            cells += if (right_aligned[i]) pad + cell else cell + pad
        lines += cells.join('  ').trim_right()
```

## See also

[Terminal colors](../docs.md#terminal-colors) in the manual and [os](os.md).
