use t 'test'

-- The message of a panic that the runtime makes from a constant reaches `outcome`, as that of `panic('...')` does.
-- Before, it was 'Spawned thread did not finish.' (N-259).
fn div(a int) -> int:
    return 5 / a

fn text(o Outcome[int]) -> str:
    switch o:
        case .done |n|: return str(n)
        case .panicked |msg|: return msg
        case .cancelled: return 'cancelled'

t.eq('5', text((spawn div(1)).outcome()))
t.eq('Division by zero.', text((spawn div(0)).outcome()))

-- A panic of a thread inside a thread keeps the message of each step.
fn outer(a int) -> int:
    return (spawn div(a)).await()
t.eq('Spawned thread panicked: Division by zero.', text((spawn outer(0)).outcome()))

-- A result whose `@deinit` panics with a constant message. The result that the main thread gets does not.
type Bad:
    with NoCopy
    n int
fn (&Bad) @send(dst Thread) -> Bad:
    return Bad{n: 1}
fn (&Bad) @deinit():
    _ = 1 / self.n
fn bad() -> Bad:
    return Bad{n: 0}
switch (spawn bad()).outcome():
    case .panicked |msg|: t.eq("The result's destructor panicked: Division by zero.", msg)
    else: t.fail('no panic')

--cytest: pass
