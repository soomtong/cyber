type Box:
    v [1]str
fn (scope &Box) @index_addr(i int) -> scope &str:
    print('index')
    return &self.v[0]
fn mk(n int) -> str:
    print('mk')
    return 'x%{n}y'
fn work():
    b := Box{v: {'a'}}
    x := b[0] + mk(3)
    print(x)
    b[0] += mk(4)
    print(b[0])
work()
