use test

-- `spawn` of a function with no parameters: its arguments are a `FnTuple` with no fields, a value with no size (with
-- `-Dmir -Dno-inline` the code generated through the MIR, `src/mir_bc.zig`). Not in wasm, which has no threads.

fn work() -> int:
    return 7

test.eq((spawn work()).await(), 7)
--cytest: pass
