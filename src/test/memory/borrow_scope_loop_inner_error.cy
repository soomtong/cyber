-- A loop that goes over what a `scope` call returns keeps it to the end of the loop, and the call marks only the lists
-- that it lends. A function that can return a list inside their elements is refused there, also for a span that the
-- loop goes over by value and for a literal that holds the result (N-332).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) top() -> scope [&]E:
    return self.es.span()
fn (scope &H) inner() -> scope [&]int:
    return self.es[0].items[0].ns.span()
fn main():
    h := H{es: {E{items: {mk(5)}}}}
    for h.top() |e|: print(e.items.len())
    for h.inner() |x|:
        print(x)

--cytest: error
--CompileError: `h.inner()` can borrow into a list inside an element of a list or a vector that `inner` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():19:9:
--    for h.inner() |x|:
--        ^~~~~~~~~
--
