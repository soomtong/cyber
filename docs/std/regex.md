# regex

Searches, splits and rewrites text with regular expressions. Matching never backtracks, so no pattern makes one search
take exponential time. For nested brackets and other recursive input use [peg](peg.md).

```cy
use regex
use test

re := regex.compile(`(?P<key>\w+)=(\d+)`)!
line := 'retries=3 timeout=250'
test.eq('retries=3', re.find(line).?.text)
for re.captures_all(line) |i, c|:
    test.eq(if (i == 0) '3' else '250', c[2])
test.eq('3=retries 250=timeout', re.replace_all(line, '$2=$key'))
```

## API

| Name | What it does |
| --- | --- |
| `compile(pattern)`, `compile(pattern, &&diag)` | A `Regex`, or `error.Syntax` or `error.TooBig`. `Diag` says why. |
| `escape(s)` | A pattern that matches `s` itself. |
| `re.is_match(s)` | Whether the pattern matches anywhere in `s`. |
| `re.find(s)`, `re.find_all(s)` | The leftmost `?Match`, or every match. A `Match` has `start`, `end`, `text`. |
| `re.captures(s)`, `re.captures_all(s)` | The groups. `c[0]` is the whole match, `c[1]`, `c['name']` are group texts. |
| `c.get(i)`, `c.get(name)` | A group as `?Match`, `none` when it took no part. |
| `re.replace(s, repl)`, `re.replace_all(s, repl)` | `repl` is text with `$1`, `$name`, or a function of `Captures`. |
| `re.split(s)`, `re.split(s, limit)` | The pieces between matches. |

`cyber doc --api regex` prints every signature.

## Gotchas

A match can be anywhere in the input, like `re.search` of Python. To test the whole text, anchor the pattern with
`^(?:...)$`.

`$` is the end of the input only. It does not match before a last line feed as in Python and Perl. `\s` and `[^a]`
match line feeds, so a search over a whole file can run across lines. `(?m)` makes `^` and `$` work by line.

`\d`, `\w` and `\s` are Unicode aware. `\d` also matches digits that `int.parse` rejects. Write `[0-9]` for ASCII.

```cy
use regex
use test

test.assert(!regex.compile(`foo$`)!.is_match('foo\n'))
digits := regex.compile(`\d+`)!.find('１２').?.text
test.eq('１２', digits)
test.eq(-1, int.parse(digits) !else -1)
```

Write patterns in backticks. In a quoted string `'\d'` is a compile error. A backtick string does not interpolate
`%{...}`, so build a pattern with a variable from a quoted string or with `+`, and pass text from a user through
`regex.escape`.

```cy
use regex
use test

name := 'a.b'
re := regex.compile('^' + regex.escape(name) + `\d$`)!
test.assert(re.is_match('a.b1'))
test.assert(!re.is_match('axb1'))
```

The replacement uses `$1`, not `\1`. A name runs as far as it can, so `$1a` is the group named `1a`: write `${1}a`.
A group that does not exist gives nothing, without an error. Write `$$` for a dollar sign.

```cy
use regex
use test

re := regex.compile(`(\d+)`)!
test.eq('5px', re.replace_all('5', '${1}px'))
test.eq('', re.replace_all('5', '$1px'))
test.eq('$5', re.replace_all('5', '$$$1'))
```

`c[i]` and `c['name']` are `''` for a group that took no part in the match, and panic for a group that the pattern does
not have. `c.get` returns `none` in both cases. `find(s).?` panics when nothing matches.

`split` keeps empty pieces, also at both ends: `,a,` split at `,` gives three pieces.

There are no look-arounds, backreferences or possessive groups. `compile` returns `error.Syntax`, so a pattern from
Python or Perl can need a rewrite. A pattern over `MaxInsts` (32768) instructions is `error.TooBig`, and counted
repetitions are expanded.

`Match.start`, `Match.end` and the `start` argument of `find` are byte offsets.

One search is linear in the input. `find_all`, `replace_all` and `split` search again after each match, and a pattern
such as `a*b|a` then takes quadratic time.

## Real programs

- [regex_query.cy](../../examples/regex_query.cy): marks matches and groups, shows a compile error with a caret.
- [log_stats.cy](../../examples/log_stats.cy): parses access log lines with one anchored pattern.
- [bulk_rename.cy](../../examples/bulk_rename.cy): renames files with `replace` and a replacement function.
- [inverted_index.cy](../../examples/inverted_index.cy): splits words and query parts with `find_all` and groups.
- [csv_check.cy](../../examples/csv_check.cy): compiles patterns from a schema file and reports bad ones.
- [shortest_path.cy](../../examples/shortest_path.cy): reads lines of a small format with `captures`.

From [examples/regex_query.cy](../../examples/regex_query.cy):
```cy
fn compile(pattern str) -> ?regex.Regex:
    var diag regex.Diag = {}
    re := regex.compile(pattern, &&diag) !else:
        eprint(pattern)
        eprint('%{' '.repeat(pattern[..diag.pos].count())}^ %{diag.msg}')
        return none
    return re
```

From [examples/bulk_rename.cy](../../examples/bulk_rename.cy):
```cy
numbered := hashes.replace_all(template, |c| str(n).pad_left(c[0].len(), '0'))
to := re.replace(e.name, numbered)
```

## See also

[Regular expressions](../docs.md#regular-expressions) in the manual, which lists the syntax, and [peg](peg.md).
