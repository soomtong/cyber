use t 'test'
type Res:
    id int
fn (&Res) @deinit():
    suspend
type V:
    r &int
    s str
fn view(scope x &int) -> scope V:
    q := ^Res{id: 1}
    return V{r: x, s: 'a long string that does not fit in a short string slot' + str(x.*)}
fn w():
    x := 4
    v := view(&x)
    print(v.s)
fb := fiber w()
_ = fb.resume()
_ = fb.cancel()
print('end')
