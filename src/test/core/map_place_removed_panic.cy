-- An argument removes the key: the place is looked up after it, and is missing.
fn rm(m &&Map[str, []int]) -> int:
    m.remove('a')
    return 1
m := Map[str, []int]{a: {1}}
m['a'].append(rm(&&m))

--cytest: panic
--panic: The map does not have this key.
--
--[trace]
--core:4035:9 HashMap.@index_addr:
--        panic('The map does not have this key.')
--        ^
--core:3806:16 Map.@index_addr:
--        return self.base.@index_addr(key)
--               ^
--@MainPath():6:1 main:
--m['a'].append(rm(&&m))
--^
