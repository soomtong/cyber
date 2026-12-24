use meta
use os

--| Finds files by glob patterns: patterns of file paths, as a shell reads them. `glob.glob` finds the files that fit
--| a pattern, and `glob.match` tells whether a path fits one.
--| ```cy
--| use glob
--|
--| for glob.glob('src/**/*.{cy,zig}') |file|:
--|     print(file)
--| glob.match('*.cy', 'main.cy')                 --> true
--| glob.match('*', '.env')                       --> false
--| ```
--| A pattern is a path with `/` between its parts, on Windows too:
--| - `*` is any run of characters except `/`, and `?` is one character except `/`.
--| - `**` as a whole part is any number of parts, including none: `src/**/*.cy` fits `src/a.cy` and `src/a/b/c.cy`.
--| - `[abc]` is one of the characters, `[a-z]` is one of a range, and `[!a-z]` (or `[^a-z]`) is one not in it. A `]`
--|   right after the `[` (or `[!`) is one of the characters. A `\` does not escape inside the brackets.
--| - `{cy,zig}` is one of the comma-separated choices: `*.{cy,zig}`. A choice can hold the other forms.
--| - Braces without a comma (`{a}`), and a `[` or `{` without its end, are plain text.
--| - `\` makes the next character plain: `\*` is a `*`.
--|
--| On Windows `\` is a `/` instead, as Python reads it there, and the paths that `glob` gives have `/`. Write `[*]` for
--| a plain `*` and `[{]` for a plain `{`. `C:/` is a root there. `C:` without a `/` (the current directory of a drive)
--| and UNC paths (`//server/share`) are not.
--|
--| A wildcard does not match a `.` at the start of a name, so `*` leaves out hidden files, as `ls` and bash do. Write
--| the `.` to match them (`.*`, `**/.env`).
--|
--| The module is like Python's `glob` and `fnmatch`, Node's `fs.glob` and `path.matchesGlob`, and Bun's `Glob`.

--| Returns the paths of the files and directories that fit `pattern`, sorted. A relative pattern reads from the
--| current directory and gives relative paths. A pattern that ends with `/` gives directories only, with the `/`.
--|
--| `**` at the end gives everything below, including files, and the directory before it: `src/**` gives `src` too. `**`
--| does not go into hidden directories. It does not follow links to directories either, so it does not loop. Bash and
--| Node's `fs.glob` do the same, but Python follows them.
--|
--| A directory that cannot be read is skipped. A pattern that fits nothing gives `{}`, not an error.
fn glob(pattern str) -> []str:
    var found Set[str] = {}
    for expand_braces(pattern) |p|:
        parts := collapse(p.split('/'))
        if p.starts_with('/'):
            step('/', parts[1..], &&found)
        else drive_len(p) > 0:
            -- `C:/` is a root, as `/` is.
            step(p[0..3], parts[1..], &&found)
        else:
            step('', parts, &&found)
    var res []str = found.to_slice()
    res.sort()
    return res

--| Returns whether the path `name` fits `pattern`. It reads the strings only, not the file system.
fn match(pattern str, name str) -> bool:
    names := native(name).split('/')
    for expand_braces(pattern) |p|:
        if match_parts(collapse(p.split('/')), names):
            return true
    return false

--| Returns the patterns that `pattern` stands for, with its `{a,b}` choices written out in order: `x.{a,b}` gives
--| `x.a` and `x.b`. On Windows each `\` becomes a `/` first, as in `glob`.
fn expand_braces(pattern str) -> []str:
    return expand_from(native(pattern), 0)

-- On Windows `\` is a separator, not an escape: `C:\a\*.cy` is `C:/a/*.cy`.
-fn native(pattern str) -> str:
    #if meta.system() == .windows:
        return pattern.replace('\\', '/')
    #else:
        return pattern

-- The length of the drive of a Windows path (`C:/`), or 0.
-fn drive_len(p str) -> int:
    #if meta.system() == .windows:
        if p.len() >= 3 and p[1] == ':' and p[2] == '/':
            b := p[0]
            if (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z'):
                return 3
    return 0

-- The patterns that `pattern` stands for, with the braces at or after `from` written out.
-fn expand_from(pattern str, from int) -> []str:
    open := find_brace(pattern, from) ?else return {pattern}
    -- The `}` and the `,` at the depth of the `{`.
    depth := 0
    var commas []int = {}
    close := -1
    i := open + 1
    while i < pattern.len():
        b := pattern[i]
        if b == '\\':
            i += 2
            continue
        if b == '[':
            if class_end(pattern, i) |end|:
                i = end + 1
                continue
        if b == '{':
            depth += 1
        else b == '}':
            if depth == 0:
                close = i
                break
            depth -= 1
        else b == ',' and depth == 0:
            commas += i
        i += 1
    if close < 0:
        -- `{` without its `}` is plain; a group after it still counts (`{{a,b}` gives `{a` and `{b`).
        return expand_from(pattern, open + 1)
    if commas.len() == 0:
        -- `{a}` is plain text; the braces after it still count.
        return expand_from(pattern, open + 1)
    head, tail := pattern[0..open], pattern[close + 1..]
    var res []str = {}
    start := open + 1
    commas += close
    for commas |end|:
        for expand_from(head + pattern[start..end] + tail, open) |p|:
            res += p
        start = end + 1
    return res

-- The index of the first `{` at or after `from` that does not follow a `\` and is not inside a `[...]`.
-fn find_brace(pattern str, from int) -> ?int:
    i := 0
    while i < pattern.len():
        b := pattern[i]
        if b == '\\':
            i += 2
            continue
        if b == '[':
            if class_end(pattern, i) |end|:
                i = end + 1
                continue
        if b == '{' and i >= from:
            return i
        i += 1
    return none

-- The parts with each run of `**` reduced to one `**`, which fits the same paths.
-fn collapse(parts []str) -> []str:
    var res []str = {}
    for parts |p|:
        if p == '**' and res.len() > 0 and res.last() == '**':
            continue
        res += p
    return res

-fn match_parts(pats [&]str, names [&]str) -> bool:
    -- `seen[i * (names.len() + 1) + j]` tells whether the parts from `i` were already tried against the names from `j`
    -- and did not fit. Without it each `**` would try every split again.
    seen := []bool((pats.len() + 1) * (names.len() + 1), false)
    return match_at(pats, 0, names, 0, &&seen)

-fn match_at(pats [&]str, i int, names [&]str, j int, seen &&[]bool) -> bool:
    key := i * (names.len() + 1) + j
    if seen[key]:
        return false
    seen[key] = true
    if i == pats.len():
        return j == names.len()
    if pats[i] == '**':
        -- Any number of names, none of them hidden.
        for j..names.len() + 1 |k|:
            if match_at(pats, i + 1, names, k, seen):
                return true
            if k < names.len() and names[k].starts_with('.'):
                return false
        return false
    if j == names.len():
        return false
    return match_name(pats[i], names[j]) and match_at(pats, i + 1, names, j + 1, seen)

--| Returns whether one name (without `/`) fits one part of a pattern. The part can use `*`, `?`, `[...]` and `\`, but
--| not `{}` and `**`. Here `\` escapes on Windows too, since a name has no `/`.
fn match_name(pat str, name str) -> bool:
    if name.starts_with('.') and pat.len() > 0 and (pat[0] == '*' or pat[0] == '?' or pat[0] == '['):
        return false
    return match_from(pat, name)

-fn match_from(pat str, name str) -> bool:
    pi, ni := 0, 0
    -- The place to go back to after a `*`: the pattern after it, and the name where it stopped.
    star_p, star_n := -1, -1
    while ni < name.len():
        if pi < pat.len():
            b := pat[pi]
            if b == '*':
                star_p, star_n = pi + 1, ni
                pi += 1
                continue
            if b == '?':
                pi += 1
                ni += rune_len(name[ni])
                continue
            if b == '[':
                if class_end(pat, pi) |end|:
                    r := name.rune_at(ni)
                    if in_class(pat[pi + 1..end], r):
                        pi = end + 1
                        ni += rune_len(name[ni])
                        continue
                else name[ni] == '[':
                    pi += 1
                    ni += 1
                    continue
            else:
                lit := b
                step := 1
                if b == '\\' and pi + 1 < pat.len():
                    lit = pat[pi + 1]
                    step = 2
                if name[ni] == lit:
                    pi += step
                    ni += 1
                    continue
        if star_p >= 0:
            star_n += rune_len(name[star_n])
            pi, ni = star_p, star_n
            continue
        return false
    while pi < pat.len() and pat[pi] == '*':
        pi += 1
    return pi == pat.len()

-- The length of the UTF-8 sequence that starts with `b`.
-fn rune_len(b byte) -> int:
    if b < 0x80:
        return 1
    if b >= 0xf0:
        return 4
    if b >= 0xe0:
        return 3
    if b >= 0xc0:
        return 2
    return 1

-- The index of the `]` of the class that starts at `pat[at]`; a `]` right after `[` or `[!` is a member.
-fn class_end(pat str, at int) -> ?int:
    i := at + 1
    if i < pat.len() and (pat[i] == '!' or pat[i] == '^'):
        i += 1
    if i < pat.len() and pat[i] == ']':
        i += 1
    while i < pat.len():
        if pat[i] == ']':
            return i
        i += 1
    return none

-fn in_class(class str, r int) -> bool:
    negate := class.len() > 0 and (class[0] == '!' or class[0] == '^')
    i := if (negate) 1 else 0
    found := false
    while i < class.len():
        lo := class.rune_at(i)
        i += rune_len(class[i])
        hi := lo
        if i + 1 < class.len() and class[i] == '-':
            hi = class.rune_at(i + 1)
            i += 1 + rune_len(class[i + 1])
        if r >= lo and r <= hi:
            found = true
    return found != negate

-fn join(cur str, name str) -> str:
    if cur.len() == 0:
        return name
    return if (cur.ends_with('/')) cur + name else cur + '/' + name

-fn is_dir(p str) -> bool:
    info := os.file_info(p) !else return false
    return info.kind == .directory

-fn has_wild(part str) -> bool:
    for 0..part.len() |i|:
        b := part[i]
        if b == '*' or b == '?' or b == '[' or b == '\\':
            return true
    return false

-- Whether there is a file at `p`. A link that points nowhere counts too.
-fn exists(p str) -> bool:
    _ = os.link_info(p) !else return false
    return true

-fn entries(cur str) -> []os.DirEntry:
    return os.read_dir(if (cur.len() == 0) '.' else cur) !else {}

-- Adds to `found` the paths under `cur` (`''` is the current directory) that fit the rest of the pattern.
-fn step(cur str, parts [&]str, found &&Set[str]):
    if parts.len() == 0:
        if cur.len() > 0:
            found.add(cur)
        return
    part := parts[0]
    rest := parts[1..]
    if part.len() == 0:
        -- `a//b`, or a `/` at the end, which asks for a directory.
        if rest.len() == 0:
            if cur.len() > 0 and is_dir(cur):
                found.add(if (cur.ends_with('/')) cur else cur + '/')
            return
        step(cur, rest, found)
        return
    if part == '**':
        step(cur, rest, found)
        for entries(cur) |e|:
            if e.name.starts_with('.'):
                continue
            next := join(cur, e.name)
            if e.kind == .directory:
                step(next, parts, found)
            else rest.len() == 0:
                -- `**` at the end: the files too.
                found.add(next)
        return
    if !has_wild(part):
        next := join(cur, part)
        if rest.len() == 0:
            -- A link that points nowhere is there too.
            if exists(next):
                found.add(next)
        else is_dir(next):
            step(next, rest, found)
        return
    for entries(cur) |e|:
        if !match_name(part, e.name):
            continue
        next := join(cur, e.name)
        if rest.len() == 0:
            found.add(next)
        else is_dir(next):
            step(next, rest, found)
