-- Shows how two text files differ line by line, as `diff -u` does:
--   cyber examples/text_diff.cy old.txt new.txt
--   cyber examples/text_diff.cy -U=1 -b -i -p old.txt new.txt
--   cyber examples/text_diff.cy -q old.txt new.txt
--   git show HEAD:notes.txt | cyber examples/text_diff.cy - notes.txt
--   cyber examples/text_diff.cy
-- The changes are the fewest lines to remove and add, found by Myers' algorithm, and each hunk shows `-U=` lines of
-- context around them (3 by default). `-b` takes a run of white space as one space and ignores it at the end of a line,
-- along with a missing line break at the end of a file. `-i` ignores case. `-p` puts the line that starts the
-- function, the last line before the hunk that starts with a letter, `_` or `$`, after each `@@`. `-q` only tells
-- whether the files differ, and `-` reads stdin. The exit status is 0 when the files are the same, 1 when they differ
-- and 2 on trouble, as with `diff`, so a script can test it. The output is in color on a terminal. Without files it
-- compares two versions of a small program of its own, and exits with 0.
use os
use term

const Old = ```
use os

fn area(w, h int) -> int:
    return w * h

fn main():
    rooms := []int{}
    for os.args()[1..] |a|:
        rooms += int.parse(a) !else 0
    total := 0
    for rooms |r|:
        total += area(r, r)
    print(total)
```

const New = ```
use os

fn area(w, h int) -> int:
    return w * h

fn perimeter(w, h int) -> int:
    return 2 * (w + h)

fn main():
    rooms := []int{}
    for os.args()[1..] |a|:
        rooms += int.parse(a) !else 0
    total := 0
    for rooms |r|:
        total += area(r, r)
    print('area: %{total}')
```

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(2)

-- What counts as the same line, and how the hunks look.
type Rules:
    context       int  = 3
    ignore_blanks bool = false
    ignore_case   bool = false
    heading       bool = false

-- The lines of a file. `ends_nl` is false when the last line has no line break, which the diff marks with
-- `\ No newline at end of file`.
type Text:
    name    str
    lines   []str
    ends_nl bool

fn split_text(name str, text str) -> Text:
    lines := text.split('\n')
    ends_nl := lines.last() == ''
    if ends_nl:
        _ = lines.pop()
    return {name: name, lines: lines, ends_nl: ends_nl}

fn read(file str) -> str:
    text := (if (file == '-') os.read_stdin() else os.read_file(file)) !else |err|:
        fail('%{file}: %{err}')
    return text

-- `diff` does not compare the lines of a file with a zero byte. It only tells whether the bytes differ.
fn is_binary(text str) -> bool:
    return text.contains('\0')

-- The text of a line that the comparison sees. A last line without its line break is another line than the same text
-- with one, as in `diff`: `\n` can not be in a line, so it marks the missing break. `-b` ignores the missing break too.
fn line_key(t &Text, i int, rules Rules) -> str:
    key := t.lines[i]
    if rules.ignore_case:
        key = key.lower()
    if rules.ignore_blanks:
        -- Space at the start counts, however much of it there is. A line of white space alone is an empty line.
        words := key.split()
        lead := if (key.len() > 0 and (key[0] == ' ' or key[0] == '\t')) ' ' else ''
        key = if (words.len() == 0) '' else lead + words.join(' ')
        return key
    if i == t.lines.len() - 1 and !t.ends_nl:
        key += '\n'
    return key

-- Each line as a number, the same for the lines that count as the same, so that the search compares numbers and not
-- strings.
type Keys:
    a []int
    b []int
    -- How many different lines there are: the numbers are `0..count`.
    count int

fn line_keys(a, b &Text, rules Rules) -> Keys:
    ids := Map[str, int]{}
    ka := number_lines(a, rules, &&ids)
    kb := number_lines(b, rules, &&ids)
    return {a: ka, b: kb, count: ids.size()}

fn number_lines(t &Text, rules Rules, ids &&Map[str, int]) -> []int:
    res := []int{}
    for 0..t.lines.len() |i|:
        next := ids.size()
        res += ids.get_or_put(line_key(t, i, rules), next).*
    return res

type Op enum:
    case same
    case del
    case ins

-- One step from the old file to the new. `a` and `b` are where the step is in each file: the line that it keeps,
-- removes or adds, and in the file that does not have the line, the place where it would go.
type Edit:
    op Op
    a  int
    b  int

-- A point on the grid of edits from (0, 0) to (n, m): `x` lines of `a` and `y` lines of `b` are behind it. A step right
-- removes a line of `a`, a step down adds a line of `b`, and a diagonal step keeps a line that both have, for free.
type Point:
    x int
    y int

-- The part of the grid from (left, top) to (right, bottom) that is still to be searched.
type Box:
    left   int
    top    int
    right  int
    bottom int

fn (&Box) width() -> int:
    return self.right - self.left

fn (&Box) height() -> int:
    return self.bottom - self.top

-- A part of a path from `from` to `to`: diagonal steps, at most one move right or down, and diagonal steps again.
type Snake:
    from Point
    to   Point

-- The fewest removals and additions that turn the lines `a` into `b`. A line that the other file does not have can
-- not be kept, so those lines are removed or added at once and the search sees only the others. That makes files
-- with few lines in common, such as an empty file and a long one, quick to compare. The search gives the lines that
-- are kept, and between two of them the lines of `a` are removed and then those of `b` are added, as `diff` shows
-- them.
fn edit_script(keys Keys) -> []Edit:
    in_a, in_b := []bool(keys.count, false), []bool(keys.count, false)
    for keys.a |k|:
        in_a[k] = true
    for keys.b |k|:
        in_b[k] = true
    -- The lines that may be kept, and their places.
    may_a, may_b := []int{}, []int{}
    at_a, at_b := []int{}, []int{}
    for keys.a |i, k|:
        if in_b[k]:
            may_a += k
            at_a += i
    for keys.b |j, k|:
        if in_a[k]:
            may_b += k
            at_b += j
    edits := []Edit{}
    x, y := 0, 0
    for kept_lines(may_a, may_b) |p|:
        i, j := at_a[p.x], at_b[p.y]
        add_changes(&&edits, x, i, y, j)
        edits += Edit{op: .same, a: i, b: j}
        x, y = i + 1, j + 1
    add_changes(&&edits, x, keys.a.len(), y, keys.b.len())
    return edits

-- Removes the lines `x..to_x` of `a` and adds the lines `y..to_y` of `b`.
fn add_changes(edits &&[]Edit, x, to_x, y, to_y int):
    for x..to_x |i|:
        edits += Edit{op: .del, a: i, b: y}
    for y..to_y |j|:
        edits += Edit{op: .ins, a: to_x, b: j}

-- The lines that a shortest path from `a` to `b` keeps, as the points of its diagonal steps, by Myers' algorithm ("An
-- O(ND) Difference Algorithm and Its Variations", 1986) in the variant of its section 4b that needs memory only for
-- the lines. A search from both corners of the grid finds a snake in the middle of a shortest path, and the boxes
-- before and after it are searched the same way, until the path is whole. It takes O((n + m) · d) time for `d`
-- changes. That is slow for files that share many lines in another order, such as 4,000 lines and the same lines
-- reversed, and for long files made of a few kinds of line in any order: both take seconds.
fn kept_lines(a, b []int) -> []Point:
    res := []Point{}
    path := find_path(a, b, {left: 0, top: 0, right: a.len(), bottom: b.len()}) ?else return res
    for 1..path.len() |i|:
        walk(a, b, path[i - 1], path[i], &&res)
    return res

-- The corners of a shortest path through `box`, from its top left to its bottom right. `none` for an empty box.
fn find_path(a, b []int, box Box) -> ?[]Point:
    snake := middle_snake(a, b, box) ?else return none
    head := find_path(a, b, {left: box.left, top: box.top, right: snake.from.x, bottom: snake.from.y}) ?else {snake.from}
    tail := find_path(a, b, {left: snake.to.x, top: snake.to.y, right: box.right, bottom: box.bottom}) ?else {snake.to}
    return head + tail

-- Round `d` of the search from the top left finds, on each diagonal `k = x - y`, the point furthest along that `d`
-- moves reach, and `ahead[k]` keeps its `x`. The search from the bottom right does the same backward on the diagonals
-- `c = k - delta`, where `back[c]` keeps the `y`. The first point where the two meet is on a shortest path.
fn middle_snake(a, b []int, box Box) -> ?Snake:
    size := box.width() + box.height()
    if size == 0:
        return none
    rounds := (size + 1) / 2
    -- `ahead[off + k]`, so that `k` can be below 0.
    off := rounds + 1
    ahead := []int(2 * off + 1, 0)
    back := []int(2 * off + 1, 0)
    -- So that round 0 starts at the top left and at the bottom right.
    ahead[off + 1] = box.left
    back[off + 1] = box.bottom
    delta := box.width() - box.height()
    for 0..=rounds |d|:
        for (-d..=d).step_by(2) |k|:
            -- Down from the diagonal above, or right from the one below, whichever got further.
            down := k == -d or (k != d and ahead[off + k - 1] < ahead[off + k + 1])
            px := if (down) ahead[off + k + 1] else ahead[off + k - 1]
            x := if (down) px else px + 1
            y := box.top + (x - box.left) - k
            -- The point before the move, one line up when the move was down.
            py := if (d == 0 or x != px) y else y - 1
            while x < box.right and y < box.bottom and a[x] == b[y]:
                x, y = x + 1, y + 1
            ahead[off + k] = x
            c := k - delta
            if delta % 2 != 0 and c >= -(d - 1) and c <= d - 1 and y >= back[off + c]:
                return Snake{from: {x: px, y: py}, to: {x: x, y: y}}
        for (-d..=d).step_by(2) |c|:
            up := c == -d or (c != d and back[off + c - 1] > back[off + c + 1])
            py := if (up) back[off + c + 1] else back[off + c - 1]
            y := if (up) py else py - 1
            k := c + delta
            x := box.left + (y - box.top) + k
            -- The point before the move, one line to the right when the move was up.
            px := if (d == 0 or y != py) x else x + 1
            while x > box.left and y > box.top and a[x - 1] == b[y - 1]:
                x, y = x - 1, y - 1
            back[off + c] = y
            if delta % 2 == 0 and k >= -d and k <= d and x <= ahead[off + k]:
                return Snake{from: {x: x, y: y}, to: {x: px, y: py}}
    panic('unreachable: the two searches meet by the last round.')

-- Adds the lines kept between one corner of the path and the next: diagonal steps, at most one move right or down,
-- and diagonal steps again. Taking the diagonal first keeps as many lines as the snake did.
fn walk(a, b []int, from, to Point, kept &&[]Point):
    x, y := from.x, from.y
    while x < to.x and y < to.y and a[x] == b[y]:
        kept += Point{x: x, y: y}
        x, y = x + 1, y + 1
    if to.x - x < to.y - y:
        y += 1
    else to.x - x > to.y - y:
        x += 1
    while x < to.x and y < to.y and a[x] == b[y]:
        kept += Point{x: x, y: y}
        x, y = x + 1, y + 1

-- The edits `from..to` that one `@@` shows: changes with up to `context` same lines before and after them. Two runs of
-- changes with at most twice `context` same lines between them are one hunk.
type Hunk:
    from int
    to   int

fn group_hunks(edits []Edit, context int) -> []Hunk:
    -- More context than lines would overflow `i + 1 + context`.
    around := min(context, edits.len())
    res := []Hunk{}
    for edits |i, e|:
        if e.op == .same:
            continue
        from := max(0, i - around)
        to := min(edits.len(), i + 1 + around)
        if res.len() > 0 and from <= res.last().to:
            res[res.len() - 1].to = to
        else:
            res += Hunk{from: from, to: to}
    return res

-- `start,count` of a hunk in one file, with lines counted from 1. One line is only its number. An empty range gives the
-- line before it, 0 at the start of the file.
fn range(start, count int) -> str:
    if count == 1:
        return str(start + 1)
    if count == 0:
        return '%{start},0'
    return '%{start + 1},%{count}'

-- The last line before `at` in `t` that starts with a letter, `_` or `$`, as `diff -p` finds the function a hunk is in.
-- It is the whole line, where `diff` cuts it at 40 bytes.
fn heading(t &Text, at int) -> str:
    for at..>0 |i|:
        line := t.lines[i - 1]
        if line.len() == 0:
            continue
        c := line[0]
        if (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$':
            return ' ' + line.trim_right()
    return ''

fn diff_lines(a, b &Text, edits []Edit, rules Rules) -> []str:
    out := []str{
        term.style('--- %{a.name}', {bold: true}),
        term.style('+++ %{b.name}', {bold: true}),
    }
    for group_hunks(edits, rules.context) |h|:
        first := edits[h.from]
        a_count, b_count := 0, 0
        for edits[h.from..h.to] |e|:
            if e.op != .ins:
                a_count += 1
            if e.op != .del:
                b_count += 1
        head := if (rules.heading) heading(a, first.a) else ''
        out += term.style('@@ -%{range(first.a, a_count)} +%{range(first.b, b_count)} @@', {fg: .cyan}) + head
        for edits[h.from..h.to] |e|:
            switch e.op:
                case .same:
                    out += ' ' + a.lines[e.a]
                    no_newline(&&out, a, e.a)
                case .del:
                    out += term.red('-' + a.lines[e.a])
                    no_newline(&&out, a, e.a)
                case .ins:
                    out += term.green('+' + b.lines[e.b])
                    no_newline(&&out, b, e.b)
    return out

fn no_newline(out &&[]str, t &Text, i int):
    if i == t.lines.len() - 1 and !t.ends_nl:
        out += '\\ No newline at end of file'

fn edits_of(a, b &Text, rules Rules) -> []Edit:
    return edit_script(line_keys(a, b, rules))

fn differ(edits []Edit) -> bool:
    return edits.count(|e| e.op != .same) > 0

fn parse_rules(args &os.ArgsResult) -> Rules:
    rules := Rules{
        ignore_blanks: args.contains('b'),
        ignore_case: args.contains('i'),
        heading: args.contains('p'),
    }
    if args.get('U') |v|:
        rules.context = int.parse(v) !else fail('`-U=%{v}` is not a number of lines.')
        if rules.context < 0:
            fail('`-U=` takes 0 or more lines.')
    return rules

-- Prints how the files differ and returns whether they do.
fn compare(names []str, a_text, b_text str, rules Rules, brief bool) -> !bool:
    if is_binary(a_text) or is_binary(b_text):
        if a_text == b_text:
            return false
        print('%{if (brief) 'Files' else 'Binary files'} %{names[0]} and %{names[1]} differ')
        return true
    a := split_text(names[0], a_text)
    b := split_text(names[1], b_text)
    edits := edits_of(&a, &b, rules)
    if !differ(edits):
        return false
    if brief:
        print('Files %{a.name} and %{b.name} differ')
    else:
        os.stdout().write_all(diff_lines(&a, &b, edits, rules).join('\n') + '\n')!
    return true

fn main() -> !void:
    -- `-u` asks for the unified form, which is the only one here.
    args := os.parse_args({'U', 'b', 'i', 'p', 'q', 'u'})
    files := args.rest[1..]
    if files.len() == 0:
        old := split_text('area.cy', Old.trim_left())
        new := split_text('area.cy', New.trim_left())
        rules := Rules{heading: true}
        print(diff_lines(&old, &new, edits_of(&old, &new, rules), rules).join('\n'))
        return
    if files.len() != 2:
        fail('Give the old file and the new file, or `-` for stdin, after the options: `-U=1 -b old.txt new.txt`.')
    rules := parse_rules(&args)
    a_text := read(files[0])
    -- stdin can be read once: `- -` compares it with itself.
    b_text := if (files[1] == '-' and files[0] == '-') a_text else read(files[1])
    os.exit(if (compare(files, a_text, b_text, rules, args.contains('q'))!) 1 else 0)
