use test

type H:
    xs []int

-- A global initialized from another global owns a copy of its value.
global a ^H = ^H{xs: {1}}
global b ^H = ^H{xs: {2}}
global cur ^H = a
cur = b
cur = a
test.eq({1}, cur.xs)

global xs []int = {1, 2}
global ys []int = xs
ys.append(3)
xs = {}
test.eq({1, 2, 3}, ys)

global s str = 'a' + 'b'
global t str = s
s = 'z'
test.eq('ab', t)

--cytest: pass
