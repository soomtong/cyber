use t 'test'
global cnt int = 0
global stop bool = false
type Res:
    id int
fn (&Res) @deinit():
    cnt += 1
    if stop:
        suspend
type S:
    name str
    r ^Res
    tail str
type T2:
    a S
    b S
type O:
    k int
    in T2
fn mk(i int) -> S:
    return S{name: 'name-long-string-that-is-not-short-%{i}', r: ^Res{id: i}, tail: 'tail-long-string-that-is-not-short-%{i}'}
fn w():
    h := O{k: 1, in: T2{a: mk(1), b: mk(2)}}
    x := move h.in.a
    stop = true
    h.in = T2{a: mk(3), b: mk(4)}
    stop = false
    print(h.in.a.r.id)
fn run(cancel bool):
    cnt = 0
    fb := fiber w()
    _ = fb.resume()
    if cancel:
        _ = fb.cancel()
    else:
        stop = false
        _ = fb.resume()
    stop = false
    print(cnt)
run(false)
run(true)
