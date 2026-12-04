-- A `!` in the call of an `!else` statement is checked against the error set of the function, as without the block.
type E error:
    case Bad
type Z error:
    case Worse
fn z() -> Z!bool:
    return error.Worse
fn f(b bool) -> E!void:
    return error.Bad
fn g() -> E!void:
    f(z()!) !else |err|:
        print(err)

g()!

--cytest: error
--CompileError: `!` would return `error.Worse` from a function that returns `E!void`, and the error set `E` does not have it. Add it to `E`, or handle the error here with `!else` or `try`.
--
--@MainPath():11:7:
--    f(z()!) !else |err|:
--      ^~~~
--
