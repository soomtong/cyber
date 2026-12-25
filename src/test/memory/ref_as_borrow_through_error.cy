-- A variable that holds an exclusive borrow, and a borrow that is made through it, are of the same place (N-216).
type View:
    p &&[]str

fn first(name &str, v View) -> str:
    v.p.* = {'new'}
    return name.*

fn show(xs &&[]str) -> str:
    return first(&xs[0], View{p: xs})

xs := []str{'old'}
_ = show(&&xs)

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `xs` together with another argument that borrows `xs`.
--
--@MainPath():10:26:
--    return first(&xs[0], View{p: xs})
--                         ^~~~~~~~~~~
--
