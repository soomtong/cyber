global in_fiber bool = false

fn tick():
    if in_fiber:
        suspend

type Res:
    id int
fn (&Res) @deinit():
    print('  drop %{self.id}')

fn nr(k int) -> ^Res:
    print('nr %{k}')
    tick()
    return ^Res{id: k}

fn one(k int) -> int:
    print('one %{k}')
    tick()
    return k

fn two(a int, x ^Res, y ^Res) -> int:
    return a

fn b2():
    q := [3]int{1, 2, 3}
    v := two(q[one(1)], nr(1), nr(2))

b2()
print('--')
fb := fiber b2()
in_fiber = true
_ = fb.resume()
_ = fb.resume()
_ = fb.resume()
print('cancel')
c := fb.cancel()
in_fiber = false
print('end')
