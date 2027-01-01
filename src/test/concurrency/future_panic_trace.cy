use t 'test'

-- `Future.panic_trace` gives the frames of a thread that panicked, innermost first, so that a test runner can say
-- where a case failed.
fn div(a int) -> int:
    return 5 / a

f := spawn div(0)
switch f.outcome():
    case .panicked |msg|: t.eq('Division by zero.', msg)
    else: t.fail('no panic')
trace := f.panic_trace()
first := trace.split('\n')[0]
t.assert(first.ends_with(':6:12 div:'))
t.assert(trace.contains('    return 5 / a\n'))

-- A thread that returned has no trace.
ok := spawn div(1)
switch ok.outcome():
    case .done |n|: t.eq(5, n)
    else: t.fail('panic')
t.eq('', ok.panic_trace())

--cytest: pass
