use t 'test'
global cnt int = 0
type Res:
    id int
fn (&Res) @deinit():
    cnt += 1
type S:
    name str
    r ^Res
fn mk(i int) -> S:
    return S{name: 'name-long-string-that-is-not-short-%{i}', r: ^Res{id: i}}
fn idx() -> int:
    suspend
    return 0
fn one() -> int:
    return 1
fn w():
    v := [2]S{mk(1), mk(2)}
    v[idx()] = mk(3)
fb := fiber w()
_ = fb.resume()
_ = fb.cancel()
print(cnt)
