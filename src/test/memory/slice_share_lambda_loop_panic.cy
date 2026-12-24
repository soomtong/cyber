-- A lambda in a `|&&x|` loop is another function: its locals are marked by themselves (N-61).
fn f():
    xs := [][]str{{'a'}, {'b'}}
    for xs |&&x|:
        g := fn():
            ys := [][]str{{'a'.repeat(30), 'b'}}
            t := &ys[0][0]
            v := ys
            v[0] = {'z'}
            print(t.*)
        g()

f()

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `ys[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:13 lambda:
--            v[0] = {'z'}
--            ^
--@MainPath():11:9 f:
--        g()
--        ^
--@MainPath():13:1 main:
--f()
--^
