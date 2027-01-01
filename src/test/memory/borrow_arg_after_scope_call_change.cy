use test

-- The element borrow argument is taken after a call before it that changes the list (`show(pick2(&&ns, xs), &xs[0][0],
-- xs)`), so it reads the new element (N-227).
fn pick2(scope v &&[]int, ys [][]str) -> scope &&int:
    ys[0] = {'z'}
    return &&v[0]
fn show(a &&int, s &str, ys [][]str):
    test.eq('z', s.*)
fn main():
    xs := [][]str{{'a%{1}'.repeat(3)}, {'b'}}
    ns := []int{1, 2}
    show(pick2(&&ns, xs), &xs[0][0], xs)

--cytest: pass
