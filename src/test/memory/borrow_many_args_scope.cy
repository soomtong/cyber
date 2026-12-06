use t 'test'

-- A `scope` parameter after the eighth argument: the result borrows the tenth argument.
fn pick(a int, b int, c int, d int, e int, f int, g int, h int, i int, scope xs [&]int) -> scope [&]int:
    return xs[a+b+c+d+e+f+g+h+i-45..]

xs := []int{10, 20, 30}
v := xs[1..]
s := pick(1, 2, 3, 4, 5, 6, 7, 8, 9, v)
t.eq(s.len(), 2)
t.eq(s[0], 20)

--cytest: pass
