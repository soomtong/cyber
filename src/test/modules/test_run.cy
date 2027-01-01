use t 'test'

-- `test.run` runs each case on a thread of its own, leaves out `skip` cases and benchmarks, and returns when every
-- case passed.
fn adds() -> !void:
    t.eq(4, 2 + 2)

fn never() -> !void:
    t.fail('A skipped case ran.')

global names []str = {'a'}

fn uses_global() -> !void:
    names << 'b'

t.run({
    t.it('adds', adds),
    t.it('lambda', fn() -> !void:
        t.eq('ab', 'a' + 'b')
    ),
    t.skip('later', never),
    t.bench('not without -bench', never),
    t.on_main('uses a global', uses_global),
})
t.eq(2, names.len())

--cytest: pass
