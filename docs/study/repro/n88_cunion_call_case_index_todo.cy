type T:
    v [3]i16
    b int
type U cunion:
    case v [3]i16
    case w i64
fn mk() -> T:
    return T{v=[3]i16{1, 2, 3}, b=4}
fn mku() -> U:
    return U.w(0x0003_0002_0001)
fn f():
    a := mk().v[1]
    print(a)
fn g():
    a := mku().v[1]
    print(a)
f()
g()
