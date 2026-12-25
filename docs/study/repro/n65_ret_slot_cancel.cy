-- N-65: return slot written, then a local's script @deinit suspends, fiber canceled
type Res:
    id int
fn (&Res) @deinit():
    suspend
fn f1(a str) -> str:
    r := ^Res{id: 1}
    return a + ' and a long string that does not fit in a short string slot'
fn w():
    s := f1('head')
    print(s)
fb := fiber w()
_ = fb.resume()
_ = fb.cancel()
print('end')
