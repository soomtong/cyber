-- An element of a span that a branch of an `if` expression gives records what the `scope` call borrows (N-48).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn pick(hh ^H, h2 ^H, c bool):
    r := &(if (c) hh.items() else hh.items())[0]
    h2.xs = {'zz'}
    print(r.*)

h := mk()
pick(h, h, true)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:5 pick:
--    h2.xs = {'zz'}
--    ^
--@MainPath():19:1 main:
--pick(h, h, true)
--^
