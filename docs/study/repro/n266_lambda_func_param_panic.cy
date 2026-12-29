-- N-266 (fixed): a lambda with a `Func` parameter, called with a lambda, panicked the compiler with
-- 'Expected resolved type Func.' (a release build leaked the `Func`). Prints 1.
h := fn(k Func[fn(int) -> int]) -> int:
    return 1
print(h(|n| n))
