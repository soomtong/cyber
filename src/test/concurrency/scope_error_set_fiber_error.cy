type A error:
    case X
type B error:
    case Y

fn fails_a() -> A!void:
    return error.X
fn fails_b() -> B!void:
    return error.Y

-- The error of a fiber leaves the block like at a failing `!`.
fn run() -> A!void:
    scope |s|:
        s.start(fails_a, {})
        s.start(fails_b, {})

--cytest: error
--CompileError: `!` would return `error.Y` from a function that returns `A!void`, and the error set `A` does not have it. Add it to `A`, or handle the error here with `!else` or `try`.
--
--@MainPath():15:9:
--        s.start(fails_b, {})
--        ^~~~~~~~~~~~~~~~~~~~
--