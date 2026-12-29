-- N-262 (fixed): an enum without payloads that declared a `@deinit` crashed the compiler ('TODO: E' in `semaDestructLocal`).
type E enum:
    case a
    case b
fn (&E) @deinit():
    print('d')
fn f():
    e := E.a
    g := e
f()
