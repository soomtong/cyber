type Dir:
    n int

fn dirs() -> []Dir:
    return {{n: 1}}

for dirs() |&&d|:
    d.n = 2

--cytest: error
--ParseError: `|&&x|` changes the elements of a variable or of a field (`for xs |&&x|:`, `for self.items |&&x|:`). Keep the list in a variable first.
--
--@MainPath():7:5:
--for dirs() |&&d|:
--    ^
--
