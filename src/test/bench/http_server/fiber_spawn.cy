-- Each connection is a fiber of one thread, and each request runs its handler on a thread of the pool. See README.md.
use common './common.cy'

fn handle_on_thread(req common.Request) -> str:
    return (spawn common.handle(move req)).await()

common.serve_fibers(handle_on_thread)!
