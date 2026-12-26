-- The mark of an element argument is of that element: the function can write the others, and an argument after the
-- borrow runs before the borrow is taken (N-56).
fn go(s &str, v [][]str):
    v[1] = {'c'}
    print(s.*)
    print(v[1][0])

fn f(v &&[][]str) -> int:
    v.*[0] = {'new%{1}'}
    return 1

fn show(s &str, n int):
    print(s.*)

fn main():
    xs := [][]str{{'a%{1}'}, {'b'}}
    go(&xs[0][0], xs)
    ys := xs
    show(&xs[0][0], f(&&ys))

--cytest: pass
--a1
--c
--new1
