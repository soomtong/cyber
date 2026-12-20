-- N-110 (open): a lambda that captures a `Func` parameter becomes an `OpaqueFunc`, so `wrap` does not compile:
-- 'Expected type `Func[fn(int) -> bool]`, got `OpaqueFunc[fn(int) -> bool]`.' Item 5 of
-- `project_closure_copy_capture.md` says a lambda that only captures copies is a `Func`. A lambda that captures the
-- same value inside a struct (`wrap_boxed`) is a `Func` and runs.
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
