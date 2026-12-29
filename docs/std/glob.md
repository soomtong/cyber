# glob

Finds files by a pattern such as `src/**/*.cy`, as a shell or Python's `glob` does. Use it for a set of names that a
pattern describes. To visit every file and decide in code, walk the tree with `os.open_dir(p)!.walk()`
([os](os.md)).

```cy
use glob
use os
use test

os.create_dir_all('src/lib')!
os.write_file('src/main.cy', '')!
os.write_file('src/lib/util.cy', '')!
os.write_file('src/.draft.cy', '')!
test.eq('src/lib/util.cy,src/main.cy', glob.glob('src/**/*.cy').join(','))
```

## API

| Name | What it does |
| --- | --- |
| `glob(pattern)` | The files and directories that fit, sorted. |
| `match(pattern, path)` | Whether the path string fits. It does not read the file system. |
| `match_name(pattern, name)` | The same for one name, without `{}` and `**`. |
| `expand_braces(pattern)` | The patterns that `{a,b}` stands for. |

A pattern has `*`, `?`, `[a-z]`, `[!a-z]`, `{a,b}` and, as a whole part, `**`. `cyber doc --api glob` prints every
signature.

## Gotchas

A pattern that fits nothing gives `{}`, not an error. A directory that cannot be read is skipped without a word. An
empty result can therefore mean a wrong path or missing permissions.

A wildcard does not match a leading `.`, and `**` does not enter hidden directories. Write the `.`, as in `.*` or
`**/.env`.

`*` does not cross `/`, so `match('*.cy', 'src/a.cy')` is `false`, unlike Python's `fnmatch`. Use `**/*.cy`.
`match` compares text, so `./src/a.cy` does not fit `src/*.cy`.

```cy
use glob
use test

test.eq(false, glob.match('*.cy', 'src/a.cy'))
test.eq(true, glob.match('**/*.cy', 'src/a.cy'))
test.eq(false, glob.match('src/*.cy', './src/a.cy'))
test.eq(false, glob.match('*', '.env'))
```

A name with `[`, `{`, `*` or `?` in it is a pattern. There is no function that escapes text. Write `[[]` for a `[` and
`[*]` for a `*`, or do not put a file name from outside into a pattern. To test whether one file exists, use
`os.file_exists`.

```cy
use glob
use os
use test

os.write_file('x[1].txt', '')!
test.eq(0, glob.glob('x[1].txt').len())
test.eq('x[1].txt', glob.glob('x[[]1].txt').join(','))
```

The result includes directories, and `logs/**` includes `logs` itself. Test the kind with `os.file_info` before you
read or remove. A pattern that ends with `/` gives directories only.

`**` does not follow links to directories. Python's `glob` follows them.

`~` and `$VAR` are not expanded. Build the pattern with `os.home_dir` or `os.get_env`.

A relative pattern reads from the current working directory, not from the directory of the script.

On Windows `\` is a separator, not an escape, and the results use `/`.

## Real programs

No program in [examples](../../examples) uses `glob` yet.

## See also

[Globs](../docs.md#globs) in the manual, [path](path.md) and [os](os.md).
