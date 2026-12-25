-- N-134: globals are deinitialized in declaration order, so the `@deinit` of a later global writes to a list
-- that is already gone.
type D:
    with NoCopy
    id int
fn (&&D) @deinit():
    DONE << self.id

global DONE []int = {}
global G D = D{id: 1}
print('end')
