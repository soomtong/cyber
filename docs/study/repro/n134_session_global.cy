-- N-134 (session side): a session input used to deinitialize the heap globals, the next input used freed memory.
use cy
fn run(vm &cy.VM, src str) -> str:
    res := vm.eval('repl', src, {persist_main: true})
    if res.code == cy.Success:
        return vm.value_desc(res.val_t, res.value)
    if res.code == cy.ErrorPanic:
        s := vm.panic_summary()
        return s[0..(s.index('\n') ?else s.len())]
    return vm.compile_error_summary()
vm := cy.VM()
print(run(&vm, "global xs []str = {'a'}\nxs.len()"))
print(run(&vm, "xs << 'b'\nxs.len()"))
print(run(&vm, "xs << 'c'\nxs.len()"))
