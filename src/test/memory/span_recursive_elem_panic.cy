-- The span that a `scope` function returns is inside an element (`cs[0].kids`), though its type is a span of the
-- elements of the slice. The local that keeps it marks the elements, so replacing the element panics (N-230).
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

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:5 main:
--    ys[0] = N{name: 'z'.repeat(40), kids: {}}
--    ^
--@MainPath(): main
