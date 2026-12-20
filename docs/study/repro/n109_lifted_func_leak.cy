-- N-109 (open): a `Func` value lifted with `^` is never freed. The program prints `true`, then panics at the end
-- with 'Reference cycle: 1 heap object is still alive after the program ended: `Func` x1.' There is no cycle:
-- nothing else holds `g` or `p`. The same value inside a struct, `^Box{f = p}`, is freed. Related to N-83.
type F = Func[fn(int) -> bool]

begin:
    var p F = |x| x > 1
    g := ^p
    print(g.*(3))
