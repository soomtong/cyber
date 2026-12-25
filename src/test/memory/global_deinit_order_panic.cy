type D:
    id int
fn (&&D) @deinit():
    done << self.id

global d D = D{id: 1}
global done []int = {}

--cytest: panic
--panic: Cannot use the global `done`, which is already deinitialized. At the end of the program the globals of a module are deinitialized in the reverse order of their declarations, and a module before the modules that it uses. Declare `done` before the global whose `@deinit` uses it.
--
--[trace]
--@MainPath():4:5 D.@deinit:
--    done << self.id
--    ^
--core:4758:9 @destruct[D]:
--        val.@deinit()
--        ^
--@MainPath():6:1 @deinit:
--global d D = D{id: 1}
--^
--@MainPath(): @program_deinit
--@MainPath(): main
