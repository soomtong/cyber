-- The value of `!else |e|:` borrows what its result expression borrowed: a later argument can not change it before
-- the call checks it (N-16).
type H:
    xs []str

fn first_res(scope hr &^H) -> scope !&str:
    if hr.xs.len() == 0:
        return error.Empty
    return &hr.xs[0]

fn take(s &str, n int) -> int:
    return s.len() + n

fn grow(h2 ^H) -> int:
    h2.xs = {'zz'}
    return 1

fn check(h ^H, h2 ^H):
    print(take(first_res(&h) !else |e|: return, grow(h2)))

h := ^H{xs: {'a'.repeat(30)}}
check(h, h)

--cytest: error
--CompileError: An argument borrows `h` behind a reference, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():19:26:
--    print(take(first_res(&h) !else |e|: return, grow(h2)))
--                         ^~
--
