use test

-- `acc.*` of a captured `^T` and `G.*` of a global `^T` are borrowed exclusively through a hidden local that holds
-- the reference, so the target stays alive when the method assigns the global.
type Acc:
    total int
    names []str

fn (&&Acc) add(x int):
    self.total += x
    self.names.append('n')

acc := ^Acc{total: 0, names: {}}
f := fn(x int):
    acc.*.add(x)
f(3)
f(4)
test.eq(7, acc.total)
test.eq(2, acc.names.len())

global G ^Acc = ^Acc{total: 0, names: {'a'}}

fn (&&Acc) add_reset(x int):
    G = ^Acc{total: 100, names: {}}
    self.total += x
    self.names.append('x')

G.*.add(2)
test.eq(2, G.total)
G.*.add_reset(1)
test.eq(100, G.total)
test.eq(0, G.names.len())

--cytest: pass
