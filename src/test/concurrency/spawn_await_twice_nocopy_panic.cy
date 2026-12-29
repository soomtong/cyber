fn make() -> Map[str, int]:
    return {'a': 1}

f := spawn make()
_ = f.await()
_ = f.await()

--cytest: panic
--panic: The result of this future was taken by an earlier `await` or `outcome`.
--
--[trace]
