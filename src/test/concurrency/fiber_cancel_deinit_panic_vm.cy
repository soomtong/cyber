use t 'test'
use cy

-- A VM that a host uses again after a panic inside a cancel (N-143). In a release build the next panic aborted the host.
src := """
type R:
    with NoCopy
    id int
fn (&&R) @deinit():
    panic('deinit')
fn run():
    r := R{id: 7}
    suspend
f := fiber run()
_ = f.resume()
_ = f.cancel()
"""
vm := cy.VM()
_ = vm.eval(src)
t.eq(vm.panic_summary().contains('panic: deinit'), true)
_ = vm.eval("panic('second')")
t.eq(vm.panic_summary().contains('panic: second'), true)
_ = vm.eval('a := 1 + 1')
t.eq(vm.panic_summary().contains('second'), false)

--cytest: pass
