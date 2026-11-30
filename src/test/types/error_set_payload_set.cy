use test

-- An error value is always the error case of a result, also when the payload type is an error set: a failure that
-- `!` or `return err` passes on stays a failure.
type A error:
    case X
    case Y

type B error:
    case Z

type AB = A || B

fn fa() -> A!int:
    return error.X

fn by_bang() -> AB!A:
    _ = fa()!
    return error.Z

fn by_return() -> AB!A:
    _ = fa() !else |err|:
        return err
    return error.Z

fn failed(r AB!A) -> bool:
    _ = r !else |err|:
        return err == error.X
    return false

test.eq(failed(by_bang()), true)
test.eq(failed(by_return()), true)
test.eq(by_bang().unwrap_error(), error.X)

--cytest: pass
