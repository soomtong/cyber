use t 'test'
global drops int = 0
type Res:
    id int
fn (&Res) @deinit():
    drops += 1
type Ctr:
    n int
fn n(c ^Ctr) -> int:
    c.n += 1
    return c.n - 1
fn key(c ^Ctr) -> str:
    c.n += 1
    return 'k%{c.n - 1}'
type Pair:
    r ^Res
    k int
    name str
type Inner:
    p Pair
    o ?Pair
type Base:
    br ^Res
type Der:
    b use Base
    z int
type Shape enum:
    case a Pair
    case b int
type Hold:
    v [2]Pair
fn (&&Hold) setv(c ^Ctr):
    self.v[n(c)].r = ^Res{id=100}
    self.v[n(c) - 1] = mkp(101)
fn mkp(i int) -> Pair:
    return Pair{r=^Res{id=i}, k=i, name='name-long-string-not-short-%{i}'}
fn pick(c ^Ctr, scope v &&[2]Pair) -> scope &&Pair:
    return &&v[n(c)]
fn chk(c ^Ctr, what str, exp int):
    if c.n != exp:
        print('%{what}: calls %{c.n}, expected %{exp}')
    c.n = 0
fn getp(c ^Ctr, p Ptr[Pair]) -> Ptr[Pair]:
    return *p[n(c)]
fn main2():
    c := ^Ctr{n=0}
    v := [3]Pair{mkp(1), mkp(2), mkp(3)}
    iv := [3]Inner{Inner{p=mkp(4), o=mkp(5)}, Inner{p=mkp(6), o=mkp(7)}, Inner{p=mkp(8), o=mkp(9)}}
    rv := [3]^Pair{^mkp(11), ^mkp(12), ^mkp(13)}
    pp := *v[0]
    iv[n(c)].o.?.name += 'y'
    print('calls %{c.n} v %{v[0].k} %{v[1].k} %{v[2].k} rv %{rv[0].k} %{rv[1].k} %{rv[2].k} ivo %{iv[0].o.?.k} %{iv[1].o.?.k} %{iv[0].o.?.name.len()} %{iv[1].o.?.name.len()} drops %{drops}')
main2()
