-- N-173(고침): '~wb', '~wa', 'ok'가 나와야 한다. 앞 블록의 구조체 지역에서 옮긴 필드가 같은 자리의 다음 지역에도 옮겨진 것으로 남아 중단됐다
type L:
    with NoCopy
    n str
fn (&&L) @deinit(): print('~' + self.n)
type L2:
    a ^L
    b ^L
fn pick(c int) -> int:
    if c == 1:
        w := L2{a: ^L{n: 'wa'}, b: ^L{n: 'wb'}}
        z := move w.a
    w := L2{a: ^L{n: 'wa'}, b: ^L{n: 'wb'}}
    z := move w.b
    return 5
_ = pick(4)
print('ok')
