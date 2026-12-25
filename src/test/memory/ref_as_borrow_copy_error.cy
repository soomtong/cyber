-- A copy of a value that holds an exclusive borrow points where the value points (N-216).
type View:
    p &&[]str

fn first(name &str, v View) -> str:
    v.p.* = {'new'}
    return name.*

fn show(v View) -> str:
    v2 := v
    return first(&v2.p[0], v)

xs := []str{'old'}
_ = show(View{p: &&xs})

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `v` together with another argument that borrows `v`.
--
--@MainPath():11:28:
--    return first(&v2.p[0], v)
--                           ^
--
