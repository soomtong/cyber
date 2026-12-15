-- N-79: the right side of `R.v = newq()` replaces the `^N` global `R`. The old object is released by `newq` and the
-- store goes to it. Tree and MIR paths alike.
type N:
    v int

global R ^N = ^N{v=1}

fn newq() -> int:
    R = ^N{v=200}
    return 7

fn t():
    R.v = newq()
    print(R.v)   -- 200: the 7 went to the freed object

t()
