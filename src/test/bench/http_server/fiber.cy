-- Each connection is a fiber, and its handlers run in that fiber. Everything is on one thread. See README.md.
use common './common.cy'

common.serve_fibers(common.handle)!
