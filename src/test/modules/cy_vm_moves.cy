use cy
use test

-- `cy.VM` has a `@deinit` and no `@copy`, so it is `NoCopy` and a copy moves it (N-260). A copy byte for byte used to
-- free the VM twice (segfault).
fn f() -> int:
    vm := cy.VM()
    vm2 := vm
    return vm2.eval('_ = 1 + 2').code
test.eq(cy.Success, f())

--cytest: pass
