-- The call gets a copy of the reference, which is released at the end of the statement. A borrow of it cannot stay.
type Res:
    name str

fn set(r &&^Res) -> int:
    r.* = ^Res{name: 'b'}
    return 1

fn pick(scope r ^Res, k int) -> scope &str:
    return &r.name

fn work():
    r := ^Res{name: 'a'}
    s := pick(r, set(&&r))
    print(s.*)
work()

--cytest: error
--CompileError: The result borrows from `r`, but a later argument of this call can replace `r`. Compute that argument in a statement before this one.
--
--@MainPath():14:15:
--    s := pick(r, set(&&r))
--              ^
--
