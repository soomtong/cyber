use { twice } from 'test_mods/destructure_cycle.cy'
use test

fn base() -> int:
    return 21

test.eq(42, twice())

--cytest: pass
