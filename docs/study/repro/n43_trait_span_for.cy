-- N-43 (remaining): a `for` over the span that a trait object method returns is not marked, so changing the
-- object in the loop frees the buffer the loop reads. 0.5.13 ReleaseSafe: prints 30, then a segfault (exit 134).
-- Fixed after 0.5.14: a panic 'Cannot change `h2.xs` while a call or a loop up the stack borrows `d.items()`, ...'.
-- Debug then: "Retaining untracked heap object". Documented limit (project_alias_exclusivity.md, docs.md trait section).
type Fst trait:
    fn items() -> scope [&]str

type H3:
    with Fst
    xs []str

fn (scope &H3) items() -> scope [&]str:
    return self.xs.span()

fn viadyn(d ^Dyn[Fst], h2 ^H3):
    for d.items() |x|:
        h2.xs = {'zz'}
        print(x.len())

h := ^H3{xs: {'a'.repeat(30), 'b'.repeat(30)}}
viadyn(h, h)
