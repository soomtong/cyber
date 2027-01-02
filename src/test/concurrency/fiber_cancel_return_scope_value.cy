use t 'test'

-- A fiber cancelled in a destructor that a `return` runs releases a value that holds borrows too (`V{r: x, s: ...}` of
-- a `scope` function, N-373). The value waits in the hidden local `_ret`, after the marks of its borrows, and the pads
-- release it. It leaked the string.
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
t.eq(fb.resume(), .suspended)
_ = fb.cancel()

-- With a mark of the borrow that the value returns (`&h.xs[0]`), which the locals are destructed before.
type H:
    xs []int

type W:
    r &int
    s str

fn first(scope h &H) -> scope W:
    q := ^Res{id: 2}
    return W{r: &h.xs[0], s: 'another long string that does not fit in a short string slot' + str(h.xs[0])}

fn w2():
    h := H{xs: {4, 5}}
    v := first(&h)
    print(v.s)

fb2 := fiber w2()
t.eq(fb2.resume(), .suspended)
_ = fb2.cancel()

-- Not cancelled, the value is returned.
fn w3():
    h := H{xs: {6, 7}}
    v := first(&h)
    t.eq(v.r.*, 6)

fb3 := fiber w3()
while fb3.resume() != .done:
    pass
print('done')

--cytest: pass
