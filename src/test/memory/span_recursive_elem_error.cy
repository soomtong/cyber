-- The span that a `scope` function returns is inside an element (`cs[0].kids`), though its type is a span of the
-- elements of the slice (N-230). The call marks only the slice that it is lent, so a local cannot keep what it returns:
-- a change of `kids` through a copy would free the elements (N-325).
type N:
    name str
    kids []N
fn pick(scope cs [&]N) -> scope [&]N:
    return cs[0].kids.span()
fn main():
    xs := []N{N{name: 'a'.repeat(30), kids: {N{name: 'k'.repeat(30), kids: {}}}}, N{name: 'b'.repeat(30), kids: {}}}
    ys := xs
    s := pick(xs)
    ys[0] = N{name: 'z'.repeat(40), kids: {}}
    print(s[0].name)

--cytest: error
--CompileError: `pick(xs)` can borrow into a list inside an element of a list or a vector that `pick` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():12:10:
--    s := pick(xs)
--         ^~~~~~~~
--
