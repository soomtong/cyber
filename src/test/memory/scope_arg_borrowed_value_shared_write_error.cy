-- The `scope` argument borrows a value that holds a shared borrow. The returned `&Tok` can be that borrow or point into
-- the value, and the call does not tell which, so a write through it is an error. Returning `&&Tok` lets the write
-- through (`scope_arg_literal_ex_write`, N-225).
type Tok:
    s []str
    n int

type P:
    toks []Tok
    names &[]str

fn peek(scope p &&P) -> scope &Tok:
    return &p.toks[0]

ns := {'a'}
p := P{toks: {Tok{s: {'q%{1}'}, n: 1}}, names: &ns}
peek(&&p).s = {'z%{3}'}
print(p.toks[0].s[0])

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():17:1:
--peek(&&p).s = {'z%{3}'}
--^~~~~~~~~~~~~~~~~~~~~~~
--
