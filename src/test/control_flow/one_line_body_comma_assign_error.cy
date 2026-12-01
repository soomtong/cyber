-- In an argument list, a `,` ends the one-line body of a lambda, so the body can not be a multiple assignment.
fn run(f fn() -> void):
    f()

a := ^1
b := ^2
run(fn(): a.*, b.* = b.*, a.*)

--cytest: error
--ParseError: A `,` in an argument list ends the one-line body of a lambda before it. Write the body as an indented block to assign more than one value.
--
--@MainPath():7:20:
--run(fn(): a.*, b.* = b.*, a.*)
--                   ^
--