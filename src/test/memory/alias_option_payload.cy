use test

-- The payload of an option (`?T`) is in its holder: a method that has the holder can change it, and a method on a list
-- in the payload finds the list after its arguments.
type P:
    s str
    xs []str
type H:
    o ?P
fn (&&H) run():
    self.o.?.s = 'x%{1}'
    self.o.?.xs << 'y%{1}'

q := ^H{o: P{s: 'a', xs: {}}}
q.*.run()
test.eq(q.o.?.s, 'x1')
test.eq(q.o.?.xs, []str{'y1'})

global R ^H = ^H{o: P{s: 'a', xs: {}}}
fn swap() -> str:
    R = ^H{o: P{s: 'b', xs: {'c%{1}'}}}
    return 'd%{1}'
_ = R.o.?.xs.contains(swap())
R.o.?.xs[0] = swap()
test.eq(R.o.?.xs, []str{'d1'})
hs := []H{H{o: P{s: 'a', xs: {}}}}
hs[0].o.?.xs << 'z%{1}'
test.eq(hs[0].o.?.xs, []str{'z1'})

--cytest: pass
