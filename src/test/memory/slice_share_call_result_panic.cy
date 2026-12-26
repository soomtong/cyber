-- An element of a slice that a call returns is checked against the marks too (N-56).
type E:
    tags []str

fn id(es []E) -> []E:
    return es

fn main():
    xs := []E{E{tags: {'tag%{1}'}}}
    r := &xs[0].tags[0]
    id(xs)[0] = E{tags: {'new%{1}'}}
    print(r.*)

--cytest: panic
--panic: Cannot change `id(xs)[0]` while a local borrows `xs[0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 main:
--    id(xs)[0] = E{tags: {'new%{1}'}}
--    ^
--@MainPath(): main
