-- The outer `else` block knows that the body moved `r` before the `!` of the call.
type E error:
    case Bad
type Z error:
    case Zed
type R:
    with NoCopy
    name str
fn consume(r R):
    pass
fn f(b bool) -> E!void:
    return error.Bad
fn z() -> Z!bool:
    return error.Zed
fn g() -> !void:
    r := R{name: 'r'}
    try:
        consume(move r)
        f(z()!) !else |err|:
            print(err)
    else |err|:
        print(r.name)

g()!

--cytest: error
--CompileError: `r` was moved at 18:22. Borrow it with `&r` or clone it to use it here.
--
--@MainPath():22:15:
--        print(r.name)
--              ^
--
