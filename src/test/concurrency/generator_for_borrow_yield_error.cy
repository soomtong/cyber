generator fn evens(xs []int) -> int:
    for xs |x|:
        if x % 2 == 0:
            yield x

for evens({1, 2, 3, 4}) |v|:
    print(v)

--cytest: error
--CompileError: `xs` is borrowed by the `for` loop across a `yield`. A generator moves its variables while it waits, so the loop could not go on after `yield`. Loop over the indexes instead (`for 0..xs.len() |i|:`, then `yield xs[i]`), or keep the value in a `^T`.
--
--@MainPath():4:13:
--            yield x
--            ^~~~~~~
--