use t 'test'

-- A borrow of a lambda's copy ends with the lambda, also when a local of the lambda that has a destructor holds it
-- and the body ends with `return`. The captured local is free again after the lambda.
type H:
    r &int
    pad []int

fn run() -> int:
    xs := []int{1, 2, 3}
    f := fn() -> int:
        h := H{r: &xs[0], pad: {}}
        return h.r.*
    g := fn() -> int:
        if xs.len() > 0:
            h := H{r: &xs[0], pad: {}}
            return h.r.*
        return 0
    xs.append(4)
    return f() + g() + xs.len()

t.eq(run(), 6)

--cytest: pass
