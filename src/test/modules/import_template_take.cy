use lib 'test_mods/take_template.cy'
use t 'test'

xs := []int{}
lib.push_all[int](*xs, 1, 2)
t.eq(2, xs.len())
t.eq(2, lib.total())

-- An expanded template of the module is called at compile time (N-293).
const Same = lib.same[int](7)
t.eq(7, Same)

--cytest: pass
