fn total(xs [&]int) -> int:
    s := 0
    for xs |x|:
        s += x
    return s

fn main():
    c := true
    print(total(if (c) {1, 2} else {3}))

--cytest: error
--CompileError: The value of a branch can not borrow from a temporary value of the branch. Keep the value in a local before the expression.
--
--@MainPath():9:24:
--    print(total(if (c) {1, 2} else {3}))
--                       ^~~~~~
--
