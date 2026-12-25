-- N-71: a place call (`pick(&&a).* = v`) suspends after the right side is made, then the fiber is canceled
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
fn pick(scope v &&S) -> scope &&S:
    suspend
    return v
fn w():
    a := mk(1)
    pick(&&a).* = mk(3)
fb := fiber w()
_ = fb.resume()
_ = fb.cancel()
print(cnt)
