use m './test_mods/frame_big.cy'

-- A template instance is generated in the chunk that uses it, but its frame error is shown where its source is.
print(m.g(1))

--cytest: error
--CompileError: The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of 8 bytes. Keep large data in a slice (`[]T`).
--
--@AbsPath(src/test/modules/test_mods/frame_big.cy):15:12:
--    return ret()[0] + ret()[1]
--           ^~~~~~~~
--
