-- A `scope` function takes a slice as a span and returns a borrow into an element of an element (N-230). The call marks
-- only the outer slice, so a local cannot keep the borrow: a change of the inner list through a copy would free what it
-- points into (N-325).
fn pick(scope cs [&][]str) -> scope &str:
    return &cs[0][0]
fn main():
    xs := [][]str{{"a".repeat(30)}, {"b".repeat(30)}}
    ys := xs
    t := pick(xs)
    ys[0] = {"z".repeat(40)}
    print(t.*)

--cytest: error
--CompileError: `pick(xs)` can borrow into a list inside an element of a list or a vector that `pick` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():9:10:
--    t := pick(xs)
--         ^~~~~~~~
--
