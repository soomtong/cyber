type D:
    name str
fn (&&D) @deinit():
    print(d.name)

global d D = D{name: 'a'}

--cytest: panic
--panic: Cannot use the global `d`, which is already deinitialized. At the end of the program the globals of a module are deinitialized in the reverse order of their declarations, and a module before the modules that it uses. Declare `d` before the global whose `@deinit` uses it.
--
--[trace]
--@MainPath():4:11 D.@deinit:
--    print(d.name)
--          ^
--core:4655:9 @destruct[D]:
--        val.@deinit()
--        ^
--@MainPath():6:1 @deinit:
--global d D = D{name: 'a'}
--^
--@MainPath(): @program_deinit
--@MainPath(): main
