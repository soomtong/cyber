use test

-- The left operand of `**` takes the declared type only as a hint: `{7}` is a `[1]int`, also through `?` and `!`.
var g [3]int = {7} ** 3
test.eq(7, g[2])

var x ?[3]int = {0} ** 3
test.eq(0, x.?[1])

fn f() -> ![3]int:
    return {5} ** 3
test.eq(5, f()![2])

var m [2][2]int = {{1, 2}, {3, 4}}
test.eq(4, m[1][1])

--cytest: pass
