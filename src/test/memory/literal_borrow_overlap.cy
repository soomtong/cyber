-- The borrows of one literal can point to different places of one variable, and to places of different variables (N-217).
type D:
    buf  int
    name str
    k    int

type Out:
    p &&int
    n &str

type Two:
    p &&int
    q &&int

fn add(o Out):
    o.p.* += o.n.len()

fn both(t Two):
    t.p.* += 1
    t.q.* += 2

fn at(scope xs &&[]int, i int) -> scope &&int:
    return &&xs.*[i]

fn main():
    d := D{buf: 1, name: 'abc', k: 5}
    add(Out{p: &&d.buf, n: &d.name})
    both(Two{p: &&d.buf, q: &&d.k})
    print('%{d.buf} %{d.k}')

    xs := []int{1, 2, 3}
    ys := []int{4, 5}
    both(Two{p: &&xs[0], q: &&xs[2]})
    i := 0
    both(Two{p: &&xs[i], q: &&ys[i]})
    both(Two{p: at(&&xs, 1), q: at(&&ys, 1)})
    c := true
    both(Two{p: if (c) &&xs[0] else &&xs[1], q: if (c) &&ys[0] else &&ys[1]})
    print('%{xs[0]} %{xs[1]} %{xs[2]} %{ys[0]} %{ys[1]}')

--cytest: pass
--5 7
--4 3 5 8 7
