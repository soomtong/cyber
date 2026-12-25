use test

-- A method that takes the receiver by value is called through a borrow with a copy of the value.
type P:
    x int
    s str

fn (P) val() -> str:
    return '%{self.x}%{self.s}'

fn f(p &P) -> str:
    return p.val()

fn f2(p &&P) -> str:
    return p.val()

q := P{x: 3, s: 'a'}
test.eq('3a', f(&q))
test.eq('3a', f2(&&q))

-- The `@slice` of a span takes the span by value.
fn tail(s &&[&]int) -> int:
    t := s[1..]
    return t.len() + s[0]

fn tail2(s &[&]int) -> int:
    return s[1..].len()

xs := []int{4, 5, 6}
sp := xs.span()
test.eq(6, tail(&&sp))
test.eq(2, tail2(&sp))

--cytest: pass
