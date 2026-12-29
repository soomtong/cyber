# peg

Matches text with a parsing expression grammar: patterns with rules that call each other, in the syntax of the `re`
module of LPeg. Use it for nested or many-part formats. For a flat pattern use [regex](regex.md), and for JSON, TOML
or CSV use [json](json.md), [toml](toml.md) or [csv](csv.md).

```cy
use peg
use test

p := peg.compile("""
    list <- '(' item (',' item)* ')'
    item <- list / {:num: %d+ :}
""")!
c := p.parse('(1,(22,3),4)')!
nums := c.all('num')
test.eq(4, nums.len())
test.eq('22', nums[1].text)
```

## API

| Name | What it does |
| --- | --- |
| `compile(grammar)`, `compile(grammar, &&diag)` | A `Peg`, or `error.Syntax` or `error.TooBig`. |
| `p.parse(s)`, `p.parse(s, &&diag)` | Matches all of `s`, or `error.NoMatch`, `TooDeep`, `TooBig`. |
| `p.match(s)` | Matches at the start of `s`, not necessarily to the end. |
| `p.find(s)`, `p.find_all(s)` | The first match anywhere, or every match. |
| `p.replace_all(s, repl)`, `p.split(s)` | As in `regex`. `$0` is the match, `$1` its first capture. |
| `c.text`, `c.name`, `c.start`, `c.end`, `c.kids` | A `Capture`: a tree as the grammar nests it. |
| `c[0]`, `c['name']`, `c.get(name)`, `c.all(name)` | The captures inside `c`. |

`cyber doc --api peg` prints every signature.

## Gotchas

`match` is anchored at the start and `find` is not. Only `parse` requires the whole input. `regex.find` behaves like
`peg.find`, so use `parse` to validate.

A choice `a / b` is ordered: when `a` matches, `b` is never tried. A repetition takes all it can and gives nothing
back. Put the longer choice first, and stop a repetition with `!`, as in `(!'"' .)*`.

```cy
use peg
use test

test.assert(peg.compile(`'a' / 'ab'`)!.parse('ab') == error.NoMatch)
test.assert(peg.compile(`'a'* 'a'`)!.match('aaa') == none)
```

`c[0]` is the first capture inside `c`, not the whole match as in `regex`. The whole match is `c.text`. `c['name']` is
`''` for a name that is not there, with no panic, so a misspelled name goes unnoticed. `c[i]` panics out of range.

```cy
use peg
use test

kv := peg.compile(`{%a+} '=' {%d+}`)!
m := kv.parse('n=12')!
test.eq('n', m[0])
test.eq('n=12', m.text)
test.eq('', m['nope'])
test.eq('12:n', kv.replace_all('n=12', '$2:$1'))
```

The `%` classes are ASCII only, and `%w` has no `_`. Write `[_%w]`, not `[%w_]`, which does not compile.

```cy
use peg
use test

test.eq('a', peg.compile(`%w+`)!.match('a_b').?.text)
test.eq('a_b', peg.compile(`[_%w]+`)!.match('a_b').?.text)
test.assert(peg.compile(`[%w_]+`) == error.Syntax)
```

Write grammars in backticks or triple backticks. In a quoted string Cyber reads `\` escapes and `%{...}` before `peg`
sees the grammar.

Left recursion (`expr <- expr '+' num`) is a compile error. Write `num ('+' num)*`.

A grammar backtracks, so the time of a match has no bound. Two choices that start with the same long part read it
twice, which doubles at each level of nesting. Do not run a grammar from an untrusted source, or one like that on large
untrusted input.

Only `parse` returns errors for the limits of a match (`MaxStack` 100000, `MaxCaptures` 1000000). `match`, `find`,
`find_all`, `replace` and `split` panic. Use `parse` for input that can nest deeply.

```cy
use peg
use test

p := peg.compile(`x <- '(' x ')' / ''`)!
deep := '('.repeat(200000) + ')'.repeat(200000)
test.assert(p.parse(deep) == error.TooDeep)
```

LPeg features that call a function or build a table (`p -> name`, `p => name`, `{| p |}`) are not supported. Walk the
capture tree in your own function instead.

## Real programs

- [json_query.cy](../../examples/json_query.cy): a small `jq`, one rule for each operator level and a tree walk.
- [limit.cy](../../examples/limit.cy): parses a math function and reports the column of an error.

From [examples/json_query.cy](../../examples/json_query.cy):
```cy
pipe   <- {:pipe: comma (s '|' s comma)* :}
comma  <- {:comma: or (s ',' s or)* :}
or     <- {:or: and (s 'or' !w s and)* :}
and    <- {:and: cmp (s 'and' !w s cmp)* :}
```

From [examples/json_query.cy](../../examples/json_query.cy):
```cy
fn compile_filter(grammar &peg.Peg, text str) -> peg.Capture:
    var diag peg.Diag = {}
    m := grammar.parse(text, &&diag) !else:
        fail(3, 'The filter does not parse here:\n  %{text}\n  %{' '.repeat(diag.pos)}^')
    check_filter(&m)
    return m
```

## See also

[Parsing expression grammars](../docs.md#parsing-expression-grammars) in the manual, which lists the syntax, and
[regex](regex.md).
