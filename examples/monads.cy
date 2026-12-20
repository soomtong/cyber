-- Monads without higher-kinded types: the bind of `?T` and `!T` is already in the language (`?else return none`,
-- `!`), `[]T` gets one from a generic function, a `Writer[T]` gets one as a method that infers the next type, and
-- one `sequence` works for options, lists and results through an enum that names the type constructor, the way
-- fp-ts names it with `URItoKind` in TypeScript:
--   cyber examples/monads.cy

-- Option: `?else return none` ends the function at the first `none`, like `do` in Haskell.

fn bind(o ?%T, f fn(T) -> ?%U) -> ?U:
    x := o ?else return none
    return f(x)

fn fmap(o ?%T, f fn(T) -> %U) -> ?U:
    x := o ?else return none
    return f(x)

fn safe_div(a, b int) -> ?int:
    if b == 0: return none
    return a / b

fn half_even(n int) -> ?int:
    if n % 2 != 0: return none
    return n / 2

fn calc(x, y int) -> ?int:
    q := safe_div(x, y) ?else return none
    h := half_even(q) ?else return none
    return h + 1

print(calc(100, 5))                                              --> 11
print(calc(100, 0))                                              --> none
print(bind(safe_div(100, 5), half_even))                         --> 10
print(fmap(bind(safe_div(100, 5), half_even), |x| 'v=%{x}'))     --> v=10
print(safe_div(100, 5)?.checked_mul(3))                          --> 60

-- List: every combination, as a nondeterministic computation.

fn flat_map(xs []%T, f Func[fn(T) -> []%U]) -> []U:
    out := []U{}
    for xs |x|:
        out += f(x)
    return out

fn pure(x %T) -> []T:
    return []T{x}

type Pair(a int, b int)

ps := flat_map([]int{1, 2}, |x| flat_map([]int{10, 20}, |y| pure(Pair{x, y})))
print(ps)   --> {Pair{a=1, b=10}, Pair{a=1, b=20}, Pair{a=2, b=10}, Pair{a=2, b=20}}

-- Writer: a type template with a `bind` method that infers the type of the next value from the lambda.

type Writer[T Any]:
    value T
    log []str

fn Writer[] :: pure(x T) -> Self:
    return {value = x, log = {}}

fn (&Writer[]) bind(f Func[fn(T) -> Writer[%U]]) -> Writer[U]:
    next := f(self.value)
    return {value = next.value, log = self.log + next.log}

fn tell(x %T, msg str) -> Writer[T]:
    return {value = x, log = {msg}}

w := Writer[int].pure(3)
    .bind(|x| tell(x * 2, 'double %{x}'))
    .bind(|x| tell('n=%{x}', 'show %{x}'))
print(w.value)   --> n=6
print(w.log)     --> {'double 3', 'show 6'}

-- A type constructor by name: `App[.list, int]` is `[]int`. A `const` template parameter picks the constructor and
-- `#if` picks its code, so `sequence` below is written once. The set of constructors is closed: a new one is a new
-- case of `Kind` and a new branch in `mpure` and `mbind`.

type Kind enum:
    case option
    case list
    case result

type App[const K Kind, T Any] const:
    #if K == .option:
        return ?T
    #else K == .list:
        return []T
    #else:
        return !T

fn mpure[const K Kind, T Any](x T) -> App[K, T]:
    #if K == .list:
        return {x}
    #else:
        return x

fn mbind[const K Kind, T Any, U Any](m App[K, T], f &OpaqueFunc[fn(T) -> App[K, U]]) -> App[K, U]:
    #if K == .option:
        x := m ?else return none
        return f(x)
    #else K == .list:
        out := []U{}
        for m |x|:
            out += f(x)
        return out
    #else:
        x := m!
        return f(x)

fn mmap[const K Kind, T Any, U Any](m App[K, T], f &OpaqueFunc[fn(T) -> U]) -> App[K, U]:
    return mbind[K, T, U](m, |x| mpure[K, U](f(x)))

fn sequence[const K Kind, T Any](ms []App[K, T]) -> App[K, []T]:
    acc := mpure[K, []T]([]T{})
    for ms |m|:
        acc = mbind[K, []T, []T](acc, |xs| mmap[K, T, []T](m, |x| xs + x))
    return acc

print(sequence[.option, int]({1, 2, 3}))            --> {1, 2, 3}
print(sequence[.option, int]({1, none, 3}))         --> none
print(sequence[.list, int]({{1, 2}, {10, 20}}))     --> {{1, 10}, {1, 20}, {2, 10}, {2, 20}}
print(type.name(App[.result, str]))                 --> !str

bad := sequence[.result, int]({1, error.Boom, 3})
try:
    print(bad!)
else |err|:
    print('failed: %{err}')                          --> failed: error.Boom
