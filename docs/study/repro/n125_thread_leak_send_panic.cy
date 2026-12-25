-- N-125: the `@send` of a spawn argument panics after `@new_thread`: the `Thread` is not freed (Debug: 'leaked').
type Bad:
    with NoCopy
    n int
fn (&Bad) @send(dst Thread) -> Bad:
    panic('bad send')
fn child(b Bad) -> int:
    return b.n
_ = spawn child(Bad{n: 1})
