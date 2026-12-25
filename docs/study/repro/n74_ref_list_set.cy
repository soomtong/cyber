type Res:
    id int
global drops int = 0
fn (&Res) @deinit():
    drops += 1
    print('drop %{self.id}')
type Pair:
    r ^Res
    k int
fn mkp(i int) -> Pair:
    return Pair{r: ^Res{id: i}, k: i}
fn main2():
    q := ^[]Pair{mkp(1)}
    q[0] = mkp(9)
    print('ok %{drops}')
main2()
print('done %{drops}')
