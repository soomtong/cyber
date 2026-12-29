use t 'test'

-- A panic message of 64 KiB or more. The runtime kept the length in 16 bits, so the message was cut and its memory was
-- freed with the wrong length, which ended the program (N-267).
fn fail(n int) -> int:
    panic('P'.repeat(n))

fn text(o Outcome[int]) -> str:
    switch o:
        case .done |n|: return str(n)
        case .panicked |msg|: return msg
        case .cancelled: return 'cancelled'

for {65535, 65536, 70000, 200000} |n|:
    msg := text((spawn fail(n)).outcome())
    t.eq(n, msg.len())
    t.eq(true, msg == 'P'.repeat(n))

-- `await` in a thread puts the message into its own.
fn outer(n int) -> int:
    return (spawn fail(n)).await()
t.eq('Spawned thread panicked: '.len() + 70000, text((spawn outer(70000)).outcome()).len())

--cytest: pass
