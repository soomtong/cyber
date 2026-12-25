-- A part of the capture, through another local and over the reference itself (N-57).
type S:
    n str
fn last(l ^[]S, m ^[]S):
    var prev ?&str = none
    for l.* |i, &x|:
        y := x
        prev = &y.n
    m.* = {}
    print(prev.?.*)
p := ^[]S{S{n: 'a%{1}'}}
last(p, p)

--cytest: error
--CompileError: `prev` would keep a borrow of a loop capture after the loop ends, but the place behind a reference is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then `for l |&x|:`), or keep a copy of the value.
--
--@MainPath():8:16:
--        prev = &y.n
--               ^~~~
--
