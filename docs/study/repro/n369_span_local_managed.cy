fn show(o &[][]str, p &&[]str):
    s := o.*[1].span()
    p.* = {}
    junk := []str{'99'}
    print(s[1])
    print(junk.len())
fn main():
    xs := [][]str{{'1', '5'}, {'2', '6'}}
    ys := xs
    show(&ys, &&xs[1])
