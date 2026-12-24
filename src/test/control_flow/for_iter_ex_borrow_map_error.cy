m := Map[str, int]{a = 1}
for m |&&e|:
    pass

--cytest: error
--CompileError: `|&&x|` changes the elements of a list or a vector in place, but `Map[str, int]` is neither. Iterate it with `|x|` or `|&x|`.
--
--@MainPath():2:5:
--for m |&&e|:
--    ^
--
