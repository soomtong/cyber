use diff
use random
use t 'test'

-- split_lines keeps the line breaks.
t.eq_slice({'a\n', 'b\r\n', 'c'}, diff.split_lines('a\nb\r\nc'))
t.eq(0, diff.split_lines('').len())
t.eq_slice({'\n', '\n'}, diff.split_lines('\n\n'))

-- The edits cover both sequences in order.
edits := diff.lines('a\nb\n', 'a\nc\n')
t.eq(3, edits.len())
t.eq(diff.Op.equal, edits[0].op)
t.eq(diff.Op.delete, edits[1].op)
t.eq(1, edits[1].a_start)
t.eq(2, edits[1].a_end)
t.eq(diff.Op.insert, edits[2].op)
t.eq(1, edits[2].b_start)
t.eq(2, edits[2].b_end)
t.eq(0, diff.lines('', '').len())
t.eq(diff.Op.insert, diff.lines('', 'x\n')[0].op)

-- items: any keys of a map.
ie := diff.items([]int{1, 2, 3, 4}, []int{1, 3, 4, 5})
t.eq(4, ie.len())
t.eq(diff.Op.delete, ie[1].op)
t.eq(diff.Op.insert, ie[3].op)
t.eq(4, ie[3].a_start)

-- unified, as `diff -u` prints it.
old := 'one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n'
new := 'one\n2\nthree\nfour\nfive\nsix\nseven\neight\nnine\n10\neleven\n'
t.eq('''--- a/n.txt
+++ b/n.txt
@@ -1,5 +1,5 @@
 one
-two
+2
 three
 four
 five
@@ -7,4 +7,5 @@
 seven
 eight
 nine
-ten
+10
+eleven
''', diff.unified(old, new, {from: 'a/n.txt', to: 'b/n.txt'}))
-- With one line of context, and none.
t.eq('--- a\n+++ b\n@@ -1,3 +1,3 @@\n one\n-two\n+2\n three\n@@ -9,2 +9,3 @@\n nine\n-ten\n+10\n+eleven\n',
    diff.unified(old, new, {context: 1}))
t.eq('--- a\n+++ b\n@@ -2 +2 @@\n-two\n+2\n@@ -10 +10,2 @@\n-ten\n+10\n+eleven\n', diff.unified(old, new, {context: 0}))
-- Two changes that are close share a hunk.
t.eq('--- a\n+++ b\n@@ -1,4 +1,4 @@\n-a\n+A\n b\n c\n-d\n+D\n', diff.unified('a\nb\nc\nd\n', 'A\nb\nc\nD\n'))
-- Nothing changed, a new file and a removed one.
t.eq('', diff.unified(old, old))
t.eq('--- a\n+++ b\n@@ -0,0 +1,2 @@\n+x\n+y\n', diff.unified('', 'x\ny\n'))
t.eq('--- a\n+++ b\n@@ -1 +0,0 @@\n-x\n', diff.unified('x\n', ''))
-- A last line without a line break.
t.eq('--- a\n+++ b\n@@ -1 +1 @@\n-x\n\\ No newline at end of file\n+x\n', diff.unified('x', 'x\n'))

-- parse: the header, with a date after a tab, and the hunks.
patches := diff.parse('diff --git a/n.txt b/n.txt\nindex 1..2 100644\n--- a/n.txt\t2027-01-01 10:00:00\n+++ b/n.txt\n@@ -1,2 +1,2 @@ fn main\n a\n-b\n+c\n')!
t.eq(1, patches.len())
t.eq('a/n.txt', patches[0].from)
t.eq('b/n.txt', patches[0].to)
h := patches[0].hunks[0]
t.eq(0, h.a_start)
t.eq(2, h.a_len)
t.eq(3, h.lines.len())
t.eq(diff.Op.delete, h.lines[1].op)
t.eq('b\n', h.lines[1].text)
-- Two files.
two := diff.parse('--- a\n+++ a\n@@ -1 +1 @@\n-x\n+y\n--- b\n+++ b\n@@ -0,0 +1 @@\n+z\n')!
t.eq(2, two.len())
t.eq('z\n', two[1].hunks[0].lines[0].text)
-- The errors.
fn parse_error(text str) -> str:
    var d diff.Diag = {}
    _ = diff.parse(text, &&d) !else |e|:
        return '%{e}: %{d.msg}'
    return 'ok'

t.eq('error.Syntax: line 1: a bad range `-x`', parse_error('@@ -x +1 @@\n'))
t.eq('error.Syntax: line 2: a line in a hunk that does not start with ` `, `-` or `+`', parse_error('@@ -1 +1 @@\n*x\n'))
t.eq('error.Syntax: line 2: the hunk ends before its 2 and 1 lines', parse_error('@@ -1,2 +1 @@\n-x\n'))
t.eq('error.Syntax: line 1: a hunk header without ` @@`', parse_error('@@ -1 +1\n'))

t.eq('error.Syntax: line 4: more lines than the hunk header says', parse_error('@@ -1 +1 @@\n-a\n+A\n+extra\n'))
t.eq('error.Syntax: line 4: more lines than the hunk header says', parse_error('@@ -1 +1 @@\n-a\n+A\n--- x\n'))
-- A removed line that starts with `-- ` is `--- ` in the hunk, not a header.
t.eq(1, diff.parse('@@ -1 +1 @@\n--- x\n+++ y\n')![0].hunks[0].lines.len() - 1)
-- The mail signature of `git format-patch` after the last hunk.
t.eq(1, diff.parse('--- a\n+++ b\n@@ -1 +1 @@\n-a\n+b\n-- \n2.45.0\n')!.len())

-- apply: the patch of `unified`, a hunk that moved, and one that does not fit.
t.eq(new, diff.apply(old, diff.unified(old, new))!)
t.eq('x\n', diff.apply('x', diff.unified('x', 'x\n'))!)
t.eq('x', diff.apply('x\n', diff.unified('x\n', 'x'))!)
-- A last line that ends with `\r` keeps it.
t.eq('b\n', diff.apply('a\r', diff.unified('a\r', 'b\n'))!)
t.eq('a\r', diff.apply('b\n', diff.unified('b\n', 'a\r'))!)
-- A hunk that only inserts goes after the line of its header, and not past the end.
t.eq('a\nX\nb\n', diff.apply('a\nb\n', '@@ -1,0 +2 @@\n+X\n')!)
t.eq('X\na\n', diff.apply('a\n', '@@ -0,0 +1 @@\n+X\n')!)
t.eq('error.Mismatch: hunk 1 (line 101) does not fit the text', apply_error('a\n', '@@ -100,0 +100 @@\n+X\n'))
moved := diff.apply('added\n' + old, diff.unified(old, new))!
t.eq('added\n' + new, moved)
fn apply_error(text str, patch str) -> str:
    var d diff.Diag = {}
    _ = diff.apply(text, patch, &&d) !else |e|:
        return '%{e}: %{d.msg}'
    return 'ok'

t.eq('error.Mismatch: hunk 2 (line 7) does not fit the text', apply_error(old.replace('seven', '7'), diff.unified(old, new)))
t.eq('error.Syntax: a patch of 2 files, not one', apply_error('x\n', '--- a\n+++ a\n@@ -1 +1 @@\n-x\n+y\n--- b\n+++ b\n@@ -0,0 +1 @@\n+z\n'))

-- Random texts: the patch turns the old text into the new one, and the edits are as few as the longest common
-- subsequence allows.
fn lcs(a [&const]str, b [&const]str) -> int:
    w := b.len() + 1
    tab := []int((a.len() + 1) * w, 0)
    for 1..a.len() + 1 |i|:
        for 1..b.len() + 1 |j|:
            tab[i * w + j] = if (a[i - 1] == b[j - 1]) tab[(i - 1) * w + j - 1] + 1 else max(tab[(i - 1) * w + j], tab[i * w + j - 1])
    return tab[a.len() * w + b.len()]

fn random_text(r &&random.Rng) -> str:
    var out []str = {}
    for 0..r.int(0..25):
        out << 'abcd'[r.int(0..4)..][0..1] + '\n'
    text := out.join('')
    if text.len() > 0 and r.int(0..4) == 0:
        return text[0..text.len() - 1]
    return text

r := random.Rng(7)
for 0..300:
    a := random_text(&&r)
    b := random_text(&&r)
    t.eq(b, diff.apply(a, diff.unified(a, b))!)
    la := diff.split_lines(a)
    lb := diff.split_lines(b)
    changed := 0
    for diff.items(la, lb) |e|:
        if e.op != .equal:
            changed += (e.a_end - e.a_start) + (e.b_end - e.b_start)
    t.eq(la.len() + lb.len() - 2 * lcs(la, lb), changed)

--cytest: pass
