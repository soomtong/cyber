-- A method that gets an element exclusively can replace what is in it: the element must not be borrowed through a
-- copy of the slice (N-61).
type E:
    tags []str

fn (&&E) reset():
    self.tags = {}

fn f():
    xs := []E{E{tags: {'a'.repeat(30)}}}
    t := &xs[0].tags[0]
    ys := xs
    ys[0].reset()
    print(t.*)

f()

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs[0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:5 f:
--    ys[0].reset()
--    ^
--@MainPath():16:1 main:
--f()
--^
