-- The same program through an embedded VM: the result code and what the next eval does.
use cy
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
res := vm.eval(src)
print('code=%{res.code} summary=[%{vm.panic_summary()}]')
res2 := vm.eval("panic('second')")
print('code=%{res2.code} summary=[%{vm.panic_summary()}]')
res3 := vm.eval("print(1 + 1)")
print('code=%{res3.code}')
