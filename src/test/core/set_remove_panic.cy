s := Set[int]{1, 2}
s.remove(5)

--cytest: panic
--panic: Missing value 5
--
--[trace]
--core:3476:9 Set.remove:
--        panic('Missing value %{x}')
--        ^
--@MainPath():2:1 main:
--s.remove(5)
--^
