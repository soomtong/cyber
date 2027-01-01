use t 'test'

t.eq(123, 123)
t.eq(1.2345, 1.2345)

-- eq_near(): an infinity is near the same infinity (N-270).
use math
t.eq_near(1.0, 1.0 + 1e-7)
t.eq_near(math.inf, math.inf)
t.eq_near(-math.inf, -math.inf)
t.eq_near(1.0, 1.5, 1.0)


-- eq() of a type that is not copied, such as a map, borrows both values to print them.
t.eq(Map[str, int]{'a': 1}, Map[str, int]{'a': 1})

--cytest: pass