-- New rejection: old accepted this and marked it right (a later `v := &sp[0].ns[0]` + change through a copy panicked).
fn main():
    rows := [][]str{{"a", "b"}, {"c"}}
    dflt := []str{"z"}
    i := 1
    sp := if (i > 0) rows[i - 1].span() else dflt.span()
    print(sp[0])
