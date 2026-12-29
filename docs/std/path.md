# path

Joins and splits path strings with `/`. Use it instead of gluing strings or splitting on `/` by hand. It never looks
at the file system. For that use [os](os.md), and to find files use [glob](glob.md).

```cy
use path
use test

p := path.join('src', 'std/path.cy')
test.eq('src/std/path.cy', p)
test.eq('path.cy', path.base(p))
test.eq('src/std', path.dir(p))
test.eq('.cy', path.ext(p))
test.eq('path', path.stem(p))
```

## API

| Name | What it does |
| --- | --- |
| `join(a, b)`, `join(parts)` | Joins with `/` and normalizes. |
| `normalize(p)` | Removes `.`, `..`, double and final `/`. |
| `base(p)`, `dir(p)` | The last name, and everything before it. |
| `ext(p)`, `stem(p)` | The extension with its `.`, and the name without it. |
| `is_absolute(p)` | Whether `p` starts with `/`. |
| `relative(base, target)` | The path from `base` to `target`, or `none`. |

`cyber doc --api path` prints every signature.

## Gotchas

`join` does not restart at an absolute part, unlike Python's `os.path.join`: `join('a', '/b')` is `'a/b'`.

`join` resolves `..`, so it does not keep user input inside a directory. Check the result with `relative`, and reject
`..` or a result that starts with `../`. This checks the text only. A symbolic link can still lead out.

```cy
use path
use test

test.eq('a/b', path.join('a', '/b'))
p := path.join('/srv/files', '../etc/passwd')
test.eq('/srv/etc/passwd', p)
test.eq('../etc/passwd', path.relative('/srv/files', p).?)
```

`normalize('a/../b')` is `'b'` even when `a` is a link to another directory, where the OS gives another file.

Empty and root inputs differ by function: `join('', '')` is `''`, `normalize('')` and `base('')` are `'.'`, and
`dir('a')` is `'.'`.

`ext` is only the last extension, and a name such as `.bashrc` has none.

```cy
use path
use test

test.eq('.gz', path.ext('a.tar.gz'))
test.eq('a.tar', path.stem('a.tar.gz'))
test.eq('', path.ext('.bashrc'))
test.eq('', path.join('', ''))
test.eq('.', path.dir('a'))
```

`\` is not a separator, so a Windows path such as `C:\a\b` is one name. Only `relative` reads `\` on Windows.

`relative` returns `?str`. It is `none` when only one path is absolute, or when `base` climbs out with `..`.

## Real programs

- [table_join.cy](../../examples/table_join.cy): names a table after its file with `stem`.
- [table_convert.cy](../../examples/table_convert.cy): picks the input format from the extension.
- [copy_tree.cy](../../examples/copy_tree.cy): makes a path absolute before the path exists.

From [examples/copy_tree.cy](../../examples/copy_tree.cy):
```cy
-- The absolute path of `p`. When `p` is not there yet, it is the absolute path of its parent followed by its name.
fn absolute(p str) -> !str:
    if os.file_exists(p):
        return os.resolve_path(p)
    return absolute(path.dir(p))! + '/' + path.base(p)
```

## See also

[Paths](../docs.md#paths) in the manual, [os](os.md) and [glob](glob.md).
