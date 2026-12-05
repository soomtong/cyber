use time

type Fail error:
    case Bad

fn work() -> Fail!void:
    time.sleep(time.millis(1))

fn run() -> Fail!void:
    scope |s|:
        s.timeout(time.millis(20))
        s.start(work, {})

--cytest: error
--CompileError: `!` would return `error.TimedOut` from a function that returns `Fail!void`, and the error set `Fail` does not have it. Add it to `Fail`, or handle the error here with `!else` or `try`.
--
--@MainPath():11:9:
--        s.timeout(time.millis(20))
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~
--
