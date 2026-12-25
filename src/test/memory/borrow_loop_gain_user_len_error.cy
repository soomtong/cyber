-- `.len()` of an element of a program type may be a `&&self` method that changes it: it names the owner (N-46; a text check that took reads apart from changes missed these in the 0.5.11 review).
type S:
    name str
fn (&&S) len() -> int:
    self.name = ''
    return 0
fn main():
    xs := []S{S{name: 'a'.repeat(30)}}
    ys := []str{'y'}
    var t &str = &ys[0]
    for 0..2 |i|:
        if i == 1:
            _ = xs[0].len()
        if i == 0:
            t = &xs[0].name
    print(t.*)

--cytest: error
--CompileError: `t` gets a borrow of `xs` in this loop that it did not hold when the loop began, and the loop names `xs` elsewhere. The next iteration could change `xs` before the checker sees the borrow. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():15:17:
--            t = &xs[0].name
--                ^~~~~~~~~~~
--
