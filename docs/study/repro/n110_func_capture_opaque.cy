-- N-110 (fixed 2026-12-20): a lambda that captured a `Func` parameter became an `OpaqueFunc`, so `wrap` did not
-- compile: 'Expected type `Func[fn(int) -> bool]`, got `OpaqueFunc[fn(int) -> bool]`.' A lambda that captured the
-- same value inside a struct (`wrap_boxed`) was a `Func`. Now both are a `Func` and it prints `false false`.
type F = Func[fn(int) -> bool]

type Box:
    f F

fn wrap_boxed(pred F) -> F:
    b := Box{f = pred}
    return |i| !b.f(i)

fn wrap(pred F) -> F:
    return |i| !pred(i)

print(wrap_boxed(|x| x > 1)(3))
print(wrap(|x| x > 1)(3))
