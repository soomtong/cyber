use t 'test'

-- Named on the command line of src/tools/check_test_cli.sh, so it runs whatever its name is.
fn adds() -> !void:
    t.eq(4, 2 + 2)

fn bad_eq() -> !void:
    t.eq(3, 2 + 2)

t.run({
    t.it('adds', adds),
    t.it('bad eq', bad_eq),
})
