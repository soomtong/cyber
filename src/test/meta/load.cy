use meta
use t 'test'

-- A file under the directory of the main source.
const self_src = meta.load('load.cy')
t.eq(true, self_src.starts_with('use meta'))
t.eq(self_src, meta.load('./load.cy'))

--cytest: pass
