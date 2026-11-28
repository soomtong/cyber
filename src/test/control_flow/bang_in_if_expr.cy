use t 'test'

fn five() -> !int:
    return 5

fn fail() -> !int:
    return error.Bad

-- With a space, `f()! else` unwraps and the `else` belongs to the `if` expression.
c := true
t.eq(5, if (c) five()! else 0)
t.eq(0, if (!c) five()! else 0)
t.eq(5, if (c) five()! else fail()!)
-- Written together, `!else` gives the default.
t.eq(7, fail() !else 7)
t.eq(7, if (c) fail() !else 7 else 0)

--cytest: pass
