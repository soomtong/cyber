-- N-227: a borrow argument of a list element after an argument that is a call giving a borrow is not marked, so the
-- callee frees the element through a copy of the list. Debug: "Retaining untracked heap object" or a wrong string.
fn pick(scope v &&[]int) -> scope &&int:
    return &&v[0]
fn show(a &&int, s &str, ys [][]str):
    ys[0] = {'c'}
    print(s.*)
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    ns := []int{1, 2}
    show(pick(&&ns), &xs[0][0], xs)
