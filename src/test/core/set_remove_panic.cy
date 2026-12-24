s := Set[int]{1, 2}
s.remove(5)

--cytest: panic
--panic: The set does not have the value 5.
--
--[trace]
--core:3670:9 Set.remove:
--        panic('The set does not have the value %{x}.')
--        ^
--@MainPath():2:1 main:
--s.remove(5)
--^
