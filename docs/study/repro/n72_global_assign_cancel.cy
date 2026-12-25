use t 'test'
global cnt int = 0
global made int = 0
fn mkr(i int) -> ^Res:
    made += 1
    return ^Res{id: i}
global stop bool = false
type Res:
    id int
fn (&Res) @deinit():
    cnt += 1
    if stop:
        suspend
type Ctr:
    n int
fn n(c ^Ctr) -> int:
    c.n += 1
    return c.n - 1
type S:
    name str
    r ^Res
    tail str
type H:
    p ^S
    o ?S
fn mk(i int) -> S:
    return S{name: 'name-long-string-that-is-not-short-%{i}', r: mkr(i), tail: 'tail-long-string-that-is-not-short-%{i}'}
global GH ?^H = none
fn w1():
    c := ^Ctr{n: 0}
    v := [3]S{mk(1), mk(2), mk(3)}
    pp := *v[0]
    pp[n(c)] = mk(4)
fn w2():
    c := ^Ctr{n: 0}
    rv := [3]^S{^mk(1), ^mk(2), ^mk(3)}
    rv[n(c)].* = mk(4)
fn w3():
    c := ^Ctr{n: 0}
    hs := [2]H{H{p: ^mk(1), o: mk(2)}, H{p: ^mk(3), o: mk(4)}}
    hs[n(c)].p.* = mk(5)
    hs[n(c)].o.?.r = mkr(6)
    hs[n(c) - 2].o = mk(7)
fn w4():
    GH = ^H{p: ^mk(1), o: mk(2)}
    GH = none
fn w5():
    m := Map[str, S]{}
    m['a'] = mk(1)
    m['a'].r = mkr(2)
    m['a'].name += 'x'
    m['a'] = mk(3)
fn w6():
    l := []?S{mk(1), mk(2)}
    l[0].?.r = mkr(3)
    l[1] = none
    l[0].?.tail += 'y'

w := w4
for 0..8 |k|:
    cnt = 0
    made = 0
    fb := fiber w()
    stop = true
    _ = fb.resume()
    for 0..k:
        if fb.status() != .done:
            _ = fb.resume()
    cancelled := fb.status() != .done
    if cancelled:
        _ = fb.cancel()
    stop = false
    GH = none
    if cnt != made:
        print('k=%{k} cancelled=%{cancelled}: made %{made}, dropped %{cnt}')
print('end')
