-- A write into a slice that a `scope` call returned through a shared borrow is still a compile error.
type H:
    xs [][]str

fn show2(h &H):
    lookup(h).*[0] = 'z%{1}'.repeat(40)

fn lookup(scope h &H) -> scope &[]str: return &h.xs[0]

fn main():
    h := H{xs: {{'a%{1}'.repeat(40)}, {'b%{1}'}}}
    show2(&h)
    print(h.xs[0][0])

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():6:5:
--    lookup(h).*[0] = 'z%{1}'.repeat(40)
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
