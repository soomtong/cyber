-- A borrow of an element of the span that a `scope` call returns borrows what the call borrows (N-45).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn main():
    h := H{xs: {'a'.repeat(30)}}
    r := &h.items()[0]
    h.xs = {'zz'}
    print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `h`, but another borrow of it is alive.
--
--@MainPath():11:5:
--    h.xs = {'zz'}
--    ^~~~~~~~~~~~~
--
