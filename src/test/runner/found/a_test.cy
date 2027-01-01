use t 'test'

-- Found by `cyber test src/test/runner/found` (src/tools/check_test_cli.sh).
fn adds() -> !void:
    t.eq(4, 2 + 2)

fn never() -> !void:
    t.fail('A skipped case ran.')

t.run({
    t.it('adds', adds),
    t.skip('later', never),
})
