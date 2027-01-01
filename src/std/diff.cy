--| Differences between texts or lists: the shortest edit script of Myers' algorithm, as `git diff` and GNU `diff` find
--| it, the unified format that they print, and applying such a patch.
--| ```cy
--| use diff
--|
--| old := 'one\ntwo\nthree\n'
--| new := 'one\n2\nthree\n'
--| print(diff.unified(old, new, {from: 'a/n.txt', to: 'b/n.txt'}))
--| --> --- a/n.txt
--| --> +++ b/n.txt
--| --> @@ -1,3 +1,3 @@
--| -->  one
--| --> -two
--| --> +2
--| -->  three
--| print(diff.apply(old, diff.unified(old, new))! == new)   --> true
--| ```
--| `lines` and `items` give the edits themselves, to show them another way. The module is like Python's `difflib`,
--| the JavaScript package `diff` and Rust's `similar`.


--| What an edit does.
type Op enum:
    --| The items are in both.
    case equal
    --| The items of the old sequence are not in the new one.
    case delete
    --| The items of the new sequence are not in the old one.
    case insert

--| A run of items that the edit script keeps, deletes or inserts: `a[a_start..a_end]` of the old sequence and
--| `b[b_start..b_end]` of the new one. A `delete` has an empty range in `b` and an `insert` one in `a`, at the place
--| where it happens. The edits cover both sequences in order, and a delete comes before the insert that replaces it.
type Edit:
    op      Op
    a_start int
    a_end   int
    b_start int
    b_end   int

--| Returns the lines of `s`, each with its `\n` (and a `\r` before it), as `lines` counts them. The last line has no
--| `\n` when `s` does not end with one. `''` has no lines.
fn split_lines(s str) -> []str:
    var out []str = {}
    start := 0
    while:
        at := s[start..].index('\n') ?else break
        out << s[start..start + at + 1]
        start += at + 1
    if start < s.len():
        out << s[start..]
    return out

--| Returns the edits that turn the lines of `a` into those of `b`, as `split_lines` gives them. A last line without
--| `\n` differs from the same line with one.
--| ```cy
--| for diff.lines('a\nb\n', 'a\nc\n') |e|:
--|     print('%{e.op} %{e.a_start}..%{e.a_end} %{e.b_start}..%{e.b_end}')
--| --> equal 0..1 0..1
--| --> delete 1..2 1..1
--| --> insert 2..2 1..2
--| ```
fn lines(a str, b str) -> []Edit:
    return items(split_lines(a), split_lines(b))

--| Returns the edits that turn the items of `a` into those of `b`. Items are the same when they are `==` and have the
--| same hash, as keys of a `Map`.
--|
--| The time grows with the length of the sequences times the number of edits, so two long sequences that share a few
--| items among many others are slow: two lists of 20,000 items with little in common take 2 seconds. Two with nothing
--| in common take no search.
fn items(a [&const]%T, b [&const]T) -> []Edit:
    -- The kernel compares ids: the same item has the same id.
    var ids Map[T, int] = {}
    ia := []int(a.len(), 0)
    for a |i, x|:
        ia[i] = id_of(&&ids, x)
    known := ids.size()
    common := false
    ib := []int(b.len(), 0)
    for b |i, x|:
        ib[i] = id_of(&&ids, x)
        if ib[i] < known:
            common = true
    del := []int(a.len(), 0)
    ins := []int(b.len(), 0)
    if common:
        marks_(ia.span(), ib.span(), del.span(), ins.span())
    else:
        -- Nothing in common: all of `a` goes and all of `b` comes, without a search.
        for 0..a.len() |i|:
            del[i] = 1
        for 0..b.len() |j|:
            ins[j] = 1
    return edits_of(del, ins)

-fn id_of(ids &&Map[%T, int], x T) -> int:
    if ids.get(x) |id|:
        return id
    id := ids.size()
    ids[x] = id
    return id

-fn edits_of(del [&const]int, ins [&const]int) -> []Edit:
    var out []Edit = {}
    i := 0
    j := 0
    while i < del.len() or j < ins.len():
        if i < del.len() and del[i] == 1:
            i2 := i
            while i2 < del.len() and del[i2] == 1:
                i2 += 1
            out << Edit{op: .delete, a_start: i, a_end: i2, b_start: j, b_end: j}
            i = i2
        else j < ins.len() and ins[j] == 1:
            j2 := j
            while j2 < ins.len() and ins[j2] == 1:
                j2 += 1
            out << Edit{op: .insert, a_start: i, a_end: i, b_start: j, b_end: j2}
            j = j2
        else:
            i2 := i
            j2 := j
            while i2 < del.len() and j2 < ins.len() and del[i2] == 0 and ins[j2] == 0:
                i2 += 1
                j2 += 1
            out << Edit{op: .equal, a_start: i, a_end: i2, b_start: j, b_end: j2}
            i = i2
            j = j2
    return out

#[bind] -fn marks_(a [&]int, b [&]int, del [&]int, ins [&]int)

--| How `unified` writes a patch.
type UnifiedOptions:
    --| The names in the header lines `---` and `+++`.
    from    str = 'a'
    to      str = 'b'
    --| The lines around each change.
    context int = 3

--| Returns the differences of the lines of `a` and `b` in the unified format of `diff -u` and `git diff`, or `''` when
--| the texts are the same. A last line without `\n` is followed by `\ No newline at end of file`.
fn unified(a str, b str) -> str:
    return unified(a, b, {})

fn unified(a str, b str, opts UnifiedOptions) -> str:
    if opts.context < 0:
        panic('Expected a context of 0 lines or more, found %{opts.context}.')
    if opts.from.index_any('\r\n'.span()) != none or opts.to.index_any('\r\n'.span()) != none:
        panic('Expected names without line breaks for the header.')
    la := split_lines(a)
    lb := split_lines(b)
    var out []str = {}
    for grouped(items(la, lb), opts.context) |group|:
        if out.len() == 0:
            out << '--- %{opts.from}\n+++ %{opts.to}\n'
        first := group[0]
        last := group[group.len() - 1]
        out << '@@ -%{range_text(first.a_start, last.a_end - first.a_start)} +%{range_text(first.b_start, last.b_end - first.b_start)} @@\n'
        for group |e|:
            switch e.op:
                case .equal:
                    for e.a_start..e.a_end |i|:
                        out << patch_line(' ', la[i])
                case .delete:
                    for e.a_start..e.a_end |i|:
                        out << patch_line('-', la[i])
                case .insert:
                    for e.b_start..e.b_end |j|:
                        out << patch_line('+', lb[j])
    return out.join('')

-- The edits of each hunk, with the equal runs at its ends cut to `n` lines, as difflib's `get_grouped_opcodes`. Two
-- changes with no more than `2 * n` equal lines between them are in one hunk.
-fn grouped(edits []Edit, n int) -> [][]Edit:
    var groups [][]Edit = {}
    changed := false
    for edits |e|:
        if e.op != .equal:
            changed = true
    if !changed:
        return groups
    var group []Edit = {}
    for edits |k, e|:
        if e.op != .equal:
            group << e
            continue
        size := e.a_end - e.a_start
        -- The context after the change before, and the one before the change after.
        head := if (k == 0) 0 else min(n, size)
        tail := if (k == edits.len() - 1) 0 else min(n, size)
        if k > 0 and k < edits.len() - 1 and size <= 2 * n:
            group << e
            continue
        if head > 0:
            group << Edit{op: .equal, a_start: e.a_start, a_end: e.a_start + head, b_start: e.b_start, b_end: e.b_start + head}
        if group.len() > 0:
            groups << group
            group = {}
        if tail > 0:
            group << Edit{op: .equal, a_start: e.a_end - tail, a_end: e.a_end, b_start: e.b_end - tail, b_end: e.b_end}
    if group.len() > 0 and !(group.len() == 1 and group[0].op == .equal):
        groups << group
    return groups

-fn range_text(start int, len int) -> str:
    -- GNU diff: a range of one line is its number, and an empty one is the line before it.
    if len == 1:
        return '%{start + 1}'
    if len == 0:
        return '%{start},0'
    return '%{start + 1},%{len}'

-fn patch_line(prefix str, line str) -> str:
    if line.ends_with('\n'):
        return prefix + line
    return prefix + line + '\n\\ No newline at end of file\n'

--| A line of a hunk: the op of its prefix (` `, `-` or `+`) and its text with the `\n`, which it lacks when the patch
--| says `\ No newline at end of file`.
type Line:
    op   Op
    text str

--| A part of a patch: the lines around a change, at `a_start` in the old text and `b_start` in the new one (counting
--| lines from 0). `a_len` and `b_len` are the lines that it has of each.
type Hunk:
    a_start int
    a_len   int
    b_start int
    b_len   int
    lines   []Line

--| The changes of one file in a unified patch.
type Patch:
    --| The names after `---` and `+++`, without a date after a tab. `''` when the patch has no header.
    from  str
    to    str
    hunks []Hunk

--| The errors of `parse` and `apply`.
type PatchError error:
    --| The text is not a unified patch: a line that no hunk can have, or a hunk whose lines do not add up to its
    --| header.
    case Syntax
    --| The lines that a hunk deletes or keeps are not in the text.
    case Mismatch

--| Where `parse` or `apply` failed: the line of the patch, or the hunk, counted from 1.
type Diag:
    msg str = ''

--| Reads the unified patch `text`: one `Patch` for each `---` and `+++` header, as `diff -u` and `git diff` write them.
--| Lines before the first header and between files, such as `diff --git ...` and `index ...`, are skipped. A patch of
--| hunks without a header is one `Patch` with empty names.
fn parse(text str) -> PatchError![]Patch:
    var diag Diag = {}
    return parse(text, &&diag)

fn parse(text str, diag &&Diag) -> PatchError![]Patch:
    var out []Patch = {}
    ls := split_lines(text)
    i := 0
    while i < ls.len():
        line := ls[i]
        if line.starts_with('--- ') and i + 1 < ls.len() and ls[i + 1].starts_with('+++ '):
            out << Patch{from: header_name(line[4..]), to: header_name(ls[i + 1][4..]), hunks: {}}
            i += 2
            continue
        if line.starts_with('@@ '):
            if out.len() == 0:
                out << Patch{from: '', to: '', hunks: {}}
            hunk := parse_hunk(&ls, &&i, diag)!
            out[out.len() - 1].hunks << hunk
            continue
        i += 1
    return out

-fn header_name(rest str) -> str:
    -- `diff -u` puts a tab and the time after the name.
    name := rest.trim_right('\n').trim_right('\r')
    if name.index('\t') |tab|:
        return name[0..tab]
    return name

-fn parse_hunk(ls &[]str, i &&int, diag &&Diag) -> PatchError!Hunk:
    head := ls[i.*].trim_right('\n').trim_right('\r')
    at := i.* + 1
    end := head[3..].index(' @@') ?else return syntax(diag, at, 'a hunk header without ` @@`')
    ranges := head[3..3 + end].split(' ')
    if ranges.len() != 2 or !ranges[0].starts_with('-') or !ranges[1].starts_with('+'):
        return syntax(diag, at, 'a hunk header that is not `@@ -a,b +c,d @@`')
    old := parse_range(ranges[0][1..]) ?else return syntax(diag, at, 'a bad range `%{ranges[0]}`')
    new := parse_range(ranges[1][1..]) ?else return syntax(diag, at, 'a bad range `%{ranges[1]}`')
    var hunk Hunk = {a_start: old.start, a_len: old.len, b_start: new.start, b_len: new.len, lines: {}}
    na := 0
    nb := 0
    i.* += 1
    while na < old.len or nb < new.len:
        if i.* >= ls.len():
            return syntax(diag, at, 'the hunk ends before its %{old.len} and %{new.len} lines')
        line := ls[i.*]
        at = i.* + 1
        -- An editor may drop the space of an empty line of context.
        blank := line == '\n' or line == '\r\n'
        first := if (blank) byte(' ') else line[0]
        op := switch first:
            case ' ' => Op.equal
            case '-' => Op.delete
            case '+' => Op.insert
            else => return syntax(diag, at, 'a line in a hunk that does not start with ` `, `-` or `+`')
        body := if (blank) line else line[1..]
        switch op:
            case .equal:
                na += 1
                nb += 1
            case .delete: na += 1
            case .insert: nb += 1
        if na > old.len or nb > new.len:
            return syntax(diag, at, 'more lines than the hunk header says')
        hunk.lines << Line{op: op, text: body}
        i.* += 1
        if i.* < ls.len() and ls[i.*].starts_with('\\'):
            hunk.lines[hunk.lines.len() - 1].text = trim_newline(body)
            i.* += 1
    -- A line of a hunk after its counted lines: the header was wrong. The `--- ` of the next file, and the `-- ` that
    -- ends a mail of `git format-patch`, are not.
    if i.* < ls.len():
        next := ls[i.*]
        at = i.* + 1
        header := next.starts_with('--- ') and i.* + 1 < ls.len() and ls[i.* + 1].starts_with('+++ ')
        if next.starts_with('+') or next.starts_with(' ') or (next.starts_with('-') and !header and next != '-- \n'):
            return syntax(diag, at, 'more lines than the hunk header says')
    return hunk

-fn syntax(diag &&Diag, line int, msg str) -> PatchError:
    diag.msg = 'line %{line}: %{msg}'
    return error.Syntax

-- The `\n` that `\ No newline at end of file` takes back. A `\r` before it is part of the line.
-fn trim_newline(s str) -> str:
    if s.ends_with('\n'):
        return s[0..s.len() - 1]
    return s

-type LineRange:
    start int
    len   int

-- `l,s` or `l`, as lines from 1, to the start from 0. An empty range names the line before it.
-fn parse_range(s str) -> ?LineRange:
    start_text := s
    len_text := '1'
    if s.index(',') |comma|:
        start_text = s[0..comma]
        len_text = s[comma + 1..]
    start := digits(start_text) ?else return none
    len := digits(len_text) ?else return none
    if len == 0:
        return LineRange{start: start, len: 0}
    if start == 0:
        return none
    return LineRange{start: start - 1, len: len}

-fn digits(s str) -> ?int:
    if s.len() == 0 or s.len() > 15:
        return none
    for s |b|:
        if b < '0' or b > '9':
            return none
    return int.parse(s) !else none

--| Applies the one file of the unified patch `patch` to `text`, and returns the new text. See `apply(text, &Patch)`.
--| A patch of several files is `error.Syntax`: `parse` it and apply each `Patch` to its file.
fn apply(text str, patch str) -> PatchError!str:
    var diag Diag = {}
    return apply(text, patch, &&diag)

fn apply(text str, patch str, diag &&Diag) -> PatchError!str:
    patches := parse(patch, diag)!
    if patches.len() != 1:
        diag.msg = 'a patch of %{patches.len()} files, not one'
        return error.Syntax
    return apply(text, &patches[0], diag)

--| Applies `patch` to `text`. Each hunk must find the lines that it keeps and deletes, in order: at the line of its
--| header, or else at the nearest line after the hunk before it, as `patch` finds a hunk that moved. It does not take
--| a hunk whose lines differ (no fuzz). `error.Mismatch` tells which hunk did not fit.
fn apply(text str, patch &Patch) -> PatchError!str:
    var diag Diag = {}
    return apply(text, patch, &&diag)

fn apply(text str, patch &Patch, diag &&Diag) -> PatchError!str:
    ls := split_lines(text)
    var out []str = {}
    -- The lines of `text` before `next` are done.
    next := 0
    -- How far the hunks before moved from their headers.
    shift := 0
    for patch.hunks |k, h|:
        var old []str = {}
        for h.lines |l|:
            if l.op != .insert:
                old << l.text
        want := h.a_start + shift
        -- A hunk that only inserts fits anywhere, so it goes where its header says: after line `a_start`.
        if old.len() == 0 and (want < next or want > ls.len()):
            diag.msg = 'hunk %{k + 1} (line %{h.a_start + 1}) does not fit the text'
            return error.Mismatch
        var at int = want
        if old.len() > 0:
            at = find_hunk(&ls, &old, want, next) ?else:
                diag.msg = 'hunk %{k + 1} (line %{h.a_start + 1}) does not fit the text'
                return error.Mismatch
        shift = at - h.a_start
        for next..at |i|:
            out << ls[i]
        for h.lines |l|:
            if l.op != .delete:
                out << l.text
        next = at + old.len()
    for next..ls.len() |i|:
        out << ls[i]
    return out.join('')

-- The line from `lo` on where `old` is in `ls`, the nearest to `want`.
-fn find_hunk(ls &[]str, old &[]str, want int, lo int) -> ?int:
    hi := ls.len() - old.len()
    if hi < lo:
        return none
    start := max(lo, min(want, hi))
    d := 0
    while start - d >= lo or start + d <= hi:
        if start + d <= hi and fits(ls, old, start + d):
            return start + d
        if d > 0 and start - d >= lo and fits(ls, old, start - d):
            return start - d
        d += 1
    return none

-fn fits(ls &[]str, old &[]str, at int) -> bool:
    for old |i, l|:
        if ls[at + i] != l:
            return false
    return true
