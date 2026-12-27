type Pair:
    a str
    b str
type Tok enum:
    case word str
    case pair Pair
t := Tok.pair(Pair{a: 'a' + 'a', b: 'b'})
x := move t.!pair.a

--cytest: error
--CompileError: Cannot move a member out of the payload of a choice or an option. Move the whole payload, or copy the member.
--
--@MainPath():8:11:
--x := move t.!pair.a
--          ^~~~~~~~~
--
