-- One value cannot hold an exclusive borrow and another borrow of the same place (N-216).
type R:
    s str

type Both:
    o &R
    p &&^R

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn show(b Both) -> str:
    b.p.* = mk('new')
    return b.o.s

r := mk('old')
_ = show(Both{o: r, p: &&r})

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow of the same place in one value.
--
--@MainPath():17:24:
--_ = show(Both{o: r, p: &&r})
--                       ^~~
--
