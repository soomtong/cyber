use test

type Shape trait:
    fn area() -> int
    fn grow(n int)

type Square:
    with Shape
    side int
    name str

fn (&Square) area() -> int:
    return self.side * self.side

fn (&Square) grow(n int):
    self.side += n
    print(self.name + ' grows')

fn mk(n int) -> ^Dyn[Shape]:
    return ^Square{side=n, name='sq%{n}'}

type H:
    s ^Dyn[Shape]

fn replace(h ^H) -> int:
    h.s = mk(50)
    return 5

fn t_order() -> int:
    h := ^H{s=mk(1)}
    h.s.grow(replace(h))
    return h.s.area()

fn t_order2() -> int:
    h := H{s=mk(1)}
    h.s.grow(replace2(&&h))
    return h.s.area()

fn replace2(h &&H) -> int:
    h.s = mk(60)
    return 5

print(t_order())
print(t_order2())
