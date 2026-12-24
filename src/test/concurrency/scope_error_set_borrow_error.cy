type A error:
    case X

fn fails_a() -> A!void:
    return error.X

fn more(s &&Scope):
    s.start(fails_a, {})

-- `more` could start a fiber with any error.
fn run() -> A!void:
    scope |s|:
        s.start(fails_a, {})
        more(&&s)

--cytest: error
--CompileError: The fibers of the `scope` block can return any `error`: the block uses `s` other than in `s.start(...)`, `s.spawn(...)`, `s.active()`, `s.timeout(...)` and `s.cancel_after(...)`, so other code can start a fiber with it, and the function returns `A!void`. Use `s` only in these calls, or give the function an open `!T` return type.
--
--@MainPath():12:5:
--    scope |s|:
--    ^~~~~~~~~~
--