use t 'test'

-- `only` runs the `only` cases and leaves out the rest, and the run fails at the end so that it does not pass in CI.
fn adds() -> !void:
    t.eq(4, 2 + 2)

fn never() -> !void:
    t.fail('A case left out by `only` ran.')

t.run({
    t.it('left out', never),
    t.only('adds', adds),
})

--cytest: panic
--panic: The run had `only` cases, so it fails. Make them `it` again.
--
--[trace]
--@MainPath():10:1 main:
--t.run({
--^
