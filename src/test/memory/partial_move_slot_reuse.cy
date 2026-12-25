-- The fields that were moved out of a local are not taken as moved for a later local in the same slot (N-173).
use t 'test'

global log str = ''

type L:
    with NoCopy
    n str

fn (&&L) @deinit():
    log = log + self.n + ' '

type L2:
    a ^L
    b ^L

fn mk(s str) -> L2:
    return L2{a: ^L{n: s + 'a'}, b: ^L{n: s + 'b'}}

fn blocks(c int):
    if c == 1:
        w := mk('0')
        z := move w.a
    w := mk('1')
    z := move w.b

fn ov(a ^L, b int) -> int:
    return 1

fn ov(a ^L, b str) -> int:
    return 2

fn overload() -> int:
    if true:
        w := mk('0')
        z := move w.a
    w := mk('1')
    return ov(move w.b, 'x')

blocks(4)
t.eq('1b 1a ', log)
log = ''
blocks(1)
t.eq('0a 0b 1b 1a ', log)
log = ''
t.eq(2, overload())
t.eq('0a 0b 1b 1a ', log)

--cytest: pass
