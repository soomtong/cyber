type It:
    ns []int
global gi []It = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn setN(r &&int):
    gi[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
    print(junk[0])
fn main():
    xs := []It{mk(1), mk(2)}
    gi = xs
    setN(&&xs[0].ns[0])
