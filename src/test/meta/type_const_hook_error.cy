use meta

type Gen const:
    return meta.new_struct([1]meta.StructField({name: 'a', type: int, offset: 0, state_offset: 0}), {})

-- The body completes the type before the methods of its name move to it.
fn (&Gen) @deinit():
    print('deinit')

--cytest: error
--CompileError: `@deinit` cannot be declared for `Gen`: a type that a `const` body creates cannot have `@deinit`, `@copy`, `@clone` or `@send` yet.
--
--@MainPath():7:6:
--fn (&Gen) @deinit():
--     ^~~
--
