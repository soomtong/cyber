-- A count that no memory holds is reported by the allocation, not lost to an overflow of `len() + n` (N-193).
xs := Array[int]{1}
xs.ensure_unused_cap(9223372036854775807)

--cytest: panic
--panic: Invalid allocation length 9223372036854775807.
--
--[trace]
--core:34:9 alloc[int]:
--        panic('Invalid allocation length %{n}.')
--        ^
--core:3448:20 Array.ensure_cap:
--        new_buf := alloc(T, final_cap).ptr
--                   ^
--core:3469:5 Array.ensure_unused_cap:
--    self.ensure_cap(if (unused > (1 << 60)) unused else self.length + unused)
--    ^
--@MainPath():3:1 main:
--xs.ensure_unused_cap(9223372036854775807)
--^
