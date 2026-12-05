use retry
use time

type Fail error:
    case Flaky
    case Fatal

fn connect() -> Fail!int:
    return error.Flaky

-- `when` takes the error set of the function, so a name outside it is a compile error.
_ = retry.run_if(retry.spaced(time.millis(1)), |_| connect(), |err| err == error.TimedOut)

--cytest: error
--CompileError: `error.TimedOut` is not in the error set `Fail`, so the comparison is always false. Its names are `Fatal` and `Flaky`.
--
--@MainPath():12:76:
--_ = retry.run_if(retry.spaced(time.millis(1)), |_| connect(), |err| err == error.TimedOut)
--                                                                           ^~~~~~~~~~~~~~
--
