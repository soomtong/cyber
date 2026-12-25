-- A global value that owns memory is not lent by `&&`: a function that holds the borrow could assign the global by
-- its name and free what the borrow points into.
type N:
    name str

fn (&&N) set(s str):
    self.name = s

global H N = {name: 'a'}
H.set('b')

--cytest: error
--CompileError: Cannot exclusively borrow the global `H`. A function could reach it by its name while it holds the borrow, and an assignment to it frees the memory that `N` owns. Copy it into a local and assign it back: `g := H`, change `g`, `H = g`.
--
--@MainPath():10:1:
--H.set('b')
--^
--