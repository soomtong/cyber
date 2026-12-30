use { base } from '../import_destructure_cycle.cy'

fn twice() -> int:
    return base() * 2
