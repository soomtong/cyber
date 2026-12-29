-- N-259: a panic of a spawned thread whose message is static (division by zero, the no-suspend panic) reaches
-- `outcome()` and `await` only as 'Spawned thread did not finish.' A `panic('x')` or an index panic keeps its message.
fn th(a int) -> int:
    return 5 / a
print((spawn th(0)).outcome())
