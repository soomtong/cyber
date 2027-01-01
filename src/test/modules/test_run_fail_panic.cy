use t 'test'

-- A case that fails, panics or returns an error ends alone: the cases after it still run, and `run` panics at the end
-- with the count.
fn adds() -> !void:
    t.eq(4, 2 + 2)

fn bad_eq() -> !void:
    t.eq(3, 2 + 2)

fn divides() -> !void:
    d := 0
    _ = 5 / d

fn parses() -> !void:
    _ = int.parse('x')!

t.run({
    t.it('bad eq', bad_eq),
    t.it('divides', divides),
    t.it('parses', parses),
    t.it('adds', adds),
})

--cytest: panic
--panic: 3 of 4 cases failed.
--
--[trace]
--@MainPath():18:1 main:
--t.run({
--^
