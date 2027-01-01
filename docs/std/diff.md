# diff

Differences between texts or lists: the shortest edit script, the unified format of `diff -u` and `git diff`, and
applying such a patch. Use it to show what a script would change, to compare the output of a command with what it
should be, and to apply a patch without `patch`.

```cy
use diff
use test

old := 'one\ntwo\nthree\n'
new := 'one\n2\nthree\n'
patch := diff.unified(old, new, {from: 'a/n.txt', to: 'b/n.txt'})
test.eq('--- a/n.txt\n+++ b/n.txt\n@@ -1,3 +1,3 @@\n one\n-two\n+2\n three\n', patch)
test.eq(new, diff.apply(old, patch)!)
```

## API

| Name | What it does |
| --- | --- |
| `unified(a, b)`, `unified(a, b, opts)` | The patch, or `''`. `opts`: `from`, `to` (the names), `context` (3). |
| `apply(text, patch)`, `apply(text, &p, &&diag)` | The new text. `error.Mismatch` when a hunk does not fit. |
| `parse(patch)`, `parse(patch, &&diag)` | A `Patch` for each file: `from`, `to`, `hunks`. `error.Syntax` for text that is not a patch. |
| `lines(a, b)` | The `Edit`s of the lines: `op` (`equal`, `delete`, `insert`), `a_start`, `a_end`, `b_start`, `b_end`. |
| `items(a, b)` | The same for two lists of map keys (numbers, strings). |
| `split_lines(s)` | The lines as `lines` counts them, each with its `\n`. |

`cyber doc --api diff` prints every signature.

## Gotchas

Lines keep their `\n`. A last line without one differs from the same line with one, and the patch says
`\ No newline at end of file` after it, as `diff` does. A file with `\r\n` has the `\r` in each line.

`apply` takes no fuzz: each hunk must find the lines that it keeps and deletes as they are. It looks for them at the
line of the hunk header and then at the nearest line after the hunk before, so a patch of a file that got lines
elsewhere still applies. A patch of several files (`git diff` of a tree) is `error.Syntax` for `apply(text, patch)`:
`parse` it and apply each `Patch` to the file that `p.to` names.

The time grows with the lengths times the number of edits. Two similar files of 20,000 lines take milliseconds, and
two with no line in common take no search, but two long files that share a few lines among many others take longer:
two lists of 20,000 with little in common take 2 seconds. Do not diff two large texts from outside in a server
without a limit on their size. `apply` looks for a hunk that moved through the rest of the text, so a patch of many
hunks that do not fit a long text is slow too.

A hunk that only inserts (`@@ -5,0 +6 @@`) has no lines to look for, so it goes after the line of its header, and is
`error.Mismatch` past the end of the text. Lines after a hunk beyond what its header counts are `error.Syntax`.

## Real programs

No program in [examples](../../examples) uses `diff` yet.

## See also

[Differences](../docs.md#differences) in the manual, [term](term.md) for colors, and [test](test.md).
