-- An unwrap capture that is stored keeps the owner of the option borrowed.
fn pick(scope p &int) -> scope ?&int:
    return p

a := Array[int]{1, 2, 3}
x := 7
var r &int = &x
if pick(&a[0]) |q|:
    r = q
a << 4
print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():10:1:
--a << 4
--^
--