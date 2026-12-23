-- `cyber check` compiles this file and `mod.cy` without running them (src/check_cli.zig).
use os
use m 'mod.cy'

print(m.greet(os.args().len()))
