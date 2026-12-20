-- A parser monad: a `Parser[T]` is a function from the text and a position to the value and the next position, or
-- `none`. `bind`, `map` and `or_else` combine small parsers into one that reads a sum such as `12+30`:
--   cyber examples/parser_monad.cy

type Step[T Any]:
    value T
    pos int

type RunFn[T Any] = Func[fn(str, int) -> ?Step[T]]

-- A function value held in a struct. A lambda that captures a `Func` parameter directly becomes an `OpaqueFunc`,
-- which can not be returned; one that captures this struct stays a `Func` (N-110 in
-- docs/study/10-findings-register.md). Drop the wrapper once that is settled.
type Fn[A Any, B Any]:
    call Func[fn(A) -> B]

type Parser[T Any]:
    run RunFn[T]

fn Parser[] :: pure(x T) -> Self:
    var r RunFn[T] = |s, i| Step[T]{value = x, pos = i}
    return {run = r}

fn (&Parser[]) bind(f Func[fn(T) -> Parser[%U]]) -> Parser[U]:
    p := self.*
    k := Fn[T, Parser[U]]{call = f}
    var r RunFn[U] = fn(s str, i int) -> ?Step[U]:
        st := p.run(s, i) ?else return none
        return k.call(st.value).run(s, st.pos)
    return {run = r}

fn (&Parser[]) map(f Func[fn(T) -> %U]) -> Parser[U]:
    k := Fn[T, U]{call = f}
    return self.bind(|x| Parser[U].pure(k.call(x)))

fn (&Parser[]) or_else(q Parser[T]) -> Parser[T]:
    p := self.*
    var r RunFn[T] = fn(s str, i int) -> ?Step[T]:
        if p.run(s, i) |st|:
            return st
        return q.run(s, i)
    return {run = r}

fn (&Parser[]) parse(s str) -> ?T:
    st := self.run(s, 0) ?else return none
    if st.pos != s.len(): return none
    return st.value

fn satisfy(pred Func[fn(byte) -> bool]) -> Parser[byte]:
    k := Fn[byte, bool]{call = pred}
    var r RunFn[byte] = fn(s str, i int) -> ?Step[byte]:
        if i >= s.len(): return none
        if !k.call(s[i]): return none
        return Step[byte]{value = s[i], pos = i + 1}
    return {run = r}

fn char(c byte) -> Parser[byte]:
    return satisfy(|b| b == c)

fn number_from(acc int) -> Parser[int]:
    var r RunFn[int] = fn(s str, i int) -> ?Step[int]:
        if i < s.len() and str.is_ascii_digit(s[i]):
            return number_from(acc * 10 + int(s[i] - '0')).run(s, i + 1)
        return Step[int]{value = acc, pos = i}
    return {run = r}

fn number() -> Parser[int]:
    return satisfy(|b| str.is_ascii_digit(b)).bind(|d| number_from(int(d - '0')))

-- A lambda captures the locals of the function right above it only, so `a` of the outer `bind` can not reach the
-- innermost lambda. Each step is a named function from a value to the next parser instead.
fn add_rhs(a int) -> Parser[int]:
    return number().map(|b| a + b)

fn plus_then(a int) -> Parser[int]:
    return char('+').bind(|op| add_rhs(a))

sum := number().bind(plus_then)
print(sum.parse('12+30'))     --> 42
print(sum.parse('12+'))       --> none
print(sum.parse('7+8x'))      --> none

alt := sum.or_else(number())
print(alt.parse('42'))        --> 42
