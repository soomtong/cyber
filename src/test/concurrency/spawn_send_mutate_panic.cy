-- Changing a copy on this thread puts a value of this thread into it: the new buffer of the list is made here.
type B:
    xs Array[str]

fn (&B) @send(dst Thread) -> B:
    var c Array[str] = dst.send(&self.xs)
    c += 'z'.repeat(30)
    return B{xs: move c}

fn (&B) @deinit():
    pass

fn f(b B) -> int:
    return b.xs.len()

var xs Array[str] = {}
xs += 'a'.repeat(40)
print(spawn f(B{xs: xs}).await())

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8496:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8513:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():18:7 main:
--print(spawn f(B{xs: xs}).await())
--      ^
