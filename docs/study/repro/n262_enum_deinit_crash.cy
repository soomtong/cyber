-- N-262: an enum without payloads that declares a `@deinit` crashes the compiler ('TODO: E' in `semaDestructLocal`).
type E enum:
    case a
    case b
fn (&E) @deinit():
    print('d')
fn f():
    e := E.a
    g := e
f()
