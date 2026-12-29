-- An element of a global map that a call takes out is checked after the call: the `@deinit` appended to it (N-149).
type T:
    id int
type G:
    with NoCopy
    t Map[int, []T]
global g ?^G = none
global armed bool = false
fn (&&T) @deinit():
    if armed:
        armed = false
        g.?.t[1].append(T{id: 5})
fn (&T) @copy() -> T:
    return T{id: self.id}
g = ^G{t: {}}
g.?.t[1] = {T{id: 1}}
g.?.t[1].append(T{id: 2})
g.?.t[1].remove(0)
print(g.?.t[1].len())
armed = true
g.?.t[1].clear()

--cytest: panic
--panic: Cannot change `g.?.t[1]` while a call up the stack borrows it, because the change would be lost. Change it after that call ends.
--
--[trace]
--core:8416:9 @taken_check:
--        panic("Cannot change `%{what}` while a call up the stack borrows it, because the change would be lost. Change it after that call ends.")
--        ^
--@MainPath():21:1 main:
--g.?.t[1].clear()
--^
