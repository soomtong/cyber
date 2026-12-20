-- N-109 (fixed 2026-12-20): a `Func` value lifted with `^` was never freed. The program printed `true`, then panicked
-- at the end with 'Reference cycle: 1 heap object is still alive after the program ended: `Func` x1.' The box was
-- marked with the type id of `Func`, so its destructor took it for the function object. Now it prints `true`.
type F = Func[fn(int) -> bool]

begin:
    var p F = |x| x > 1
    g := ^p
    print(g.*(3))
