type Box:
    v [1]str

fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[0]

global GB Box = Box{v: {'a'}}
fn work():
    GB[0] = 'x%{1}'
work()
print(GB.v[0])
