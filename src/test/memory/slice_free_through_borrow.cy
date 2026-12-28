-- Freeing or growing a buffer that a slice holds alone, through a borrow or a copy that shares it, passes when no
-- borrow points into the elements (N-221).
type It:
    s str
fn mk(s str) -> It:
    return It{s: s.concat('!')}
type L:
    items []It
fn (&&L) reset():
    self.items = {mk('r')}
fn (&&L) grow():
    for 0..20 |i|:
        self.items << mk('g%{i}')
fn clear(p &&[]It):
    p.* = {}
fn show(o &[][]It, p &&[]It):
    p.* = {mk('n')}
    print(o.*[1][0].s)
l := L{items: {mk('a'), mk('b')}}
snap := l.items
for snap |&x|:
    l.reset()
    print(x.s)
snap = l.items
for snap |&x|:
    l.grow()
    print(x.s)
xs := [][]It{{mk('a')}, {mk('b')}}
for xs |&&x|:
    x.* = {mk('c')}
for xs |&&x|:
    clear(x)
    x.* << mk('d')
    x.*.remove(0)
print(xs.len())
xs[0] = {mk('e')}
ys := xs
show(&ys, &&xs[1])
for xs[1] |&e|:
    print(e.s)
xs[1].remove(0)
xs[1] = {}
xs[0].clear()
zs := [][]It{{mk('p'), mk('q')}}
for zs |&&z|:
    v := z.*[1]
    z.*.remove(0)
    print(v.s)

--cytest: pass
