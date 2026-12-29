-- N-264 (fixed): a choice whose payloads own no memory ignores its `@deinit` and `@copy`: neither runs (`resolve_choice_type`
-- sets `managed` from the payloads only). A choice with a `str` payload runs them.
type Slot enum:
    case id int
    case none
fn (&Slot) @deinit():
    print('deinit')
fn f():
    s := Slot.id(1)
    print('in')
f()
print('end')
