use meta

--| Reads and builds path strings with `/` as the separator. The functions do not look at the file system, so
--| `normalize('a/../b')` is `'b'` even when `a` is a link. The module works like the `path` package of Go, not
--| like `path/filepath`: a Windows path with `\` is not split. Only `relative` reads such a path, on Windows.
--| Sample usage:
--| ```cy
--| use path
--|
--| p := path.join('src', 'std/path.cy')   --> 'src/std/path.cy'
--| path.base(p)                           --> 'path.cy'
--| path.dir(p)                            --> 'src/std'
--| path.ext(p)                            --> '.cy'
--| path.stem(p)                           --> 'path'
--| path.normalize('a//b/./../c/')         --> 'a/c'
--| path.is_absolute('/usr/bin')           --> true
--| ```

--| Joins two paths with `/` and normalizes the result. An empty part is skipped, and a part that starts with `/`
--| does not drop the parts before it: `join('a', '/b')` is `'a/b'`. Joining only empty parts gives `''`.
fn join(a str, b str) -> str:
    return join({a, b})

--| Joins the parts with `/` and normalizes the result, like `join(a, b)`.
fn join(parts AsSpan[str]) -> str:
    res := ''
    for parts |part|:
        if part.len() == 0:
            continue
        if res.len() == 0:
            res = part
        else:
            res = res + '/' + part
    if res.len() == 0:
        return ''
    return normalize(res)

--| Returns the shortest path that names the same place. It reads the string only:
--| - Empty parts, `.` parts and a trailing `/` are removed.
--| - A `..` is removed together with the part before it.
--| - A `..` at the start of a relative path stays, and a `..` right after the root is removed (`'/..'` is `'/'`).
--| - An empty path gives `'.'`.
fn normalize(p str) -> str:
    abs := is_absolute(p)
    parts := []str{}
    for p.split('/') |part|:
        if part.len() == 0 or part == '.':
            continue
        if part == '..':
            if parts.len() > 0 and parts.last() != '..':
                parts.remove(parts.len() - 1)
            else !abs:
                parts += part
            continue
        parts += part
    res := parts.join('/')
    if abs:
        return '/' + res
    if res.len() == 0:
        return '.'
    return res

--| Returns the last part of the path. Trailing `/` are ignored: `base('a/b/')` is `'b'`.
--| `base('/')` is `'/'` and `base('')` is `'.'`.
fn base(p str) -> str:
    if p.len() == 0:
        return '.'
    s := trim_slashes(p)
    if s.len() == 0:
        return '/'
    if s.last_index('/') |i|:
        return s[i+1..]
    return s

--| Returns the path without its last part, normalized. Trailing `/` are ignored: `dir('a/b/')` is `'a'`.
--| A path with no `/` gives `'.'`, and `dir('/a')` and `dir('/')` give `'/'`.
fn dir(p str) -> str:
    s := trim_slashes(p)
    if s.len() == 0:
        if is_absolute(p):
            return '/'
        return '.'
    if s.last_index('/') |i|:
        if i == 0:
            return '/'
        return normalize(s[..i])
    return '.'

--| Returns the extension of the last part, from its last `.`: `ext('a/b.tar.gz')` is `'.gz'`.
--| A name without a `.` gives `''`, and so does a name whose only `.` is at its start (`'.bashrc'`).
fn ext(p str) -> str:
    name := base(p)
    if name == '.' or name == '..':
        return ''
    if name.last_index('.') |i|:
        if i > 0:
            return name[i..]
    return ''

--| Returns the last part without its extension: `stem('a/b.tar.gz')` is `'b.tar'`, `stem('.bashrc')` is `'.bashrc'`.
fn stem(p str) -> str:
    name := base(p)
    e := ext(p)
    return name[..name.len() - e.len()]

--| Returns whether the path starts with `/`.
fn is_absolute(p str) -> bool:
    return p.starts_with('/')

fn trim_slashes(p str) -> str:
    return p.trim_right('/')

--| Returns the path that leads from the directory `base` to `target`: `relative('a/b', 'a/c/d')` is `'../c/d'`.
--| It reads the strings only. When both are the same place, the result is `'.'`.
--|
--| The result is `none` when one path is absolute and the other is not. It is also `none` when `base` climbs out
--| with `..` past where `target` starts, because no path of names leads back from there.
--|
--| On Windows a `\` is read as a `/`, as in `glob`. `C:/` and `//server/share` are roots there, and paths with two
--| different roots give `none`. The function is like Go's `filepath.Rel` and Node's `path.relative`.
fn relative(base str, target str) -> ?str:
    b_path, t_path := native(base), native(target)
    b_root, t_root := root_len(b_path), root_len(t_path)
    -- Windows does not tell `c:/` from `C:/`.
    if b_path[..b_root].lower() != t_path[..t_root].lower():
        return none
    b := parts_after(b_path, b_root)
    t := parts_after(t_path, t_root)
    n := 0
    while n < b.len() and n < t.len() and b[n] == t[n]:
        n += 1
    var res []str = {}
    for b[n..] |part|:
        if part == '..':
            return none
        res += '..'
    for t[n..] |part|:
        res += part
    return if (res.len() == 0) '.' else res.join('/')

-- On Windows `\` is a separator too: `os.temp_dir()` gives `C:\a` where `glob.glob` gives `C:/a`.
-fn native(p str) -> str:
    #if meta.system() == .windows:
        return p.replace('\\', '/')
    #else:
        return p

-- The length of the root that `p` starts with: `/`, and on Windows `C:/`, `C:` (the current directory of a drive) and
-- `//server/share/`. 0 for a relative path.
-fn root_len(p str) -> int:
    #if meta.system() == .windows:
        if p.len() >= 2 and p[1] == ':':
            return if (p.len() >= 3 and p[2] == '/') 3 else 2
        if p.starts_with('//'):
            names := 0
            for 2..p.len() |i|:
                if p[i] == '/':
                    names += 1
                    if names == 2: return i
            return p.len()
    return if (is_absolute(p)) 1 else 0

-- The names of `p` after its root of `root` bytes, normalized. A `..` does not climb over a root. `C:` does not stop
-- a `..`, because the current directory of a drive can have a parent.
-fn parts_after(p str, root int) -> []str:
    rest := p[root..]
    return parts_of(normalize(if (root > 0 and p[..root] != p[..1] + ':') '/' + rest else rest))

-- The names of a normalized path, without `.` and the root.
-fn parts_of(p str) -> []str:
    var res []str = {}
    for p.split('/') |part|:
        if part.len() > 0 and part != '.':
            res += part
    return res
