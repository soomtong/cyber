use money 'test_mods/money.cy'
use test

a := money.Cents.of(5).?
b := money.Cents.of(7).?
test.eq((a + b).value(), 12)
test.eq((b - a).value(), 2)
test.eq(a < b, true)
test.eq(money.Cents.of(-1), none)

--cytest: pass
