-- A multiple declaration can not keep a borrow of a temporary, like `r := &mkh().xs[0]` (N-58 review).
type H:
    xs []str

fn mkh() -> H:
    return H{xs={'t'.repeat(30)}}

fn f():
    r, n := &mkh().xs[0], 1
    print(r.*)
    print(n)

f()

--cytest: error
--CompileError: Cannot assign to local `r` with a value that has a shorter lifetime.
--
--@MainPath():9:13:
--    r, n := &mkh().xs[0], 1
--            ^~~~~~~~~~~~
--
