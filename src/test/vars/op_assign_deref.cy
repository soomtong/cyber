use t 'test'

-- `x.* op= y` through a `&&` borrow calls the `op=` method in place, as `x op= y` does.
type Acc:
    log []str

fn (&&Acc) `+=`(n int):
    self.log += 'add %{n}'

fn (&Acc) `+`(n int) -> Acc:
    return Acc{log: {'plus'}}

fn bump(a &&Acc):
    a.* += 5

acc := Acc{log: {}}
bump(&&acc)
t.eq({'add 5'}, acc.log)

fn push(xs &&[]int, x int):
    xs.* += x

var xs []int = {1}
push(&&xs, 2)
xs_copy := xs
push(&&xs, 3)
t.eq({1, 2, 3}, xs)
t.eq({1, 2}, xs_copy)

--cytest: pass
