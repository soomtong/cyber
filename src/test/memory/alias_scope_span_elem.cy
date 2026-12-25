use test

-- After the last use of a borrowed element of a `scope` call's span, the place can change (N-43).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (scope &H) fst() -> scope &str:
    return &self.xs[0]

fn elem(hh ^H, h2 ^H):
    r := &hh.items()[0]
    test.eq('a'.repeat(30), r.*)
    o := ?&str(hh.fst())
    test.eq('a'.repeat(30), o.?.*)
    h2.xs = {'zz'}
    test.eq('zz', hh.items()[0])
    test.eq(1, hh.items().len())

h := ^H{xs: {'a'.repeat(30)}}
elem(h, h)

--cytest: pass
