-- Run by `keys.cy` in a terminal of its own (`os.Pty`). Prints each key by name, then ends as the first argument says.
use os
use term

args := os.args()
mode := args[args.len() - 1]
print('ready')
if mode == 'input':
    -- `os.input` and `term` read one buffer: what `input` read past its line is the next key.
    name := os.input('')! ?else 'none'
    k := term.read_key()!.?
    print('name %{name} key %{k.name()}')
    os.exit(0)
if mode == 'select':
    items := []str{}
    for 1..16 |i|:
        items.append('item %{i}')
    print('picked %{term.select('Pick', items)!}')
    print('sure %{term.confirm('Sure?')!}')
    print('sure %{term.confirm('Again?', true)!}')
    os.exit(0)
if mode == 'select_int':
    -- Ctrl-C in a menu: the list goes away and the cursor comes back before SIGINT ends the program.
    print('picked %{term.select('Pick', {'a', 'b'})!}')
    os.exit(0)
-- A `Trap` and raw mode that start and end in another order than they were made: the signal handler stays right.
if mode == 'trap_first':
    trap_first()!
    os.exit(0)
if mode == 'trap_between':
    trap_between()!
    os.exit(0)
keys := term.raw({signals: mode != 'nosig'})!
print('raw')
while keys.read()! |k|:
    print('key %{k.name()}')
    switch k.name():
        case 'q': break
        case 'x': os.exit(4)
        case 'p': panic('boom')
        else: pass

fn read_all(keys &&term.Raw) -> !void:
    print('raw')
    while keys.read()! |k|:
        print('key %{k.name()}')
        if k.name() == 'q':
            break

-- The `Trap` is made before raw mode and ends first.
fn trap_first() -> !void:
    var holder ?os.Trap = os.trap({.interrupt})
    var keys term.Raw = term.raw()!
    holder = none
    read_all(&&keys)!

-- Raw mode, then a `Trap`, then raw mode ends, then the `Trap`, then raw mode again.
fn trap_between() -> !void:
    var a ?term.Raw = term.raw()!
    var tr ?os.Trap = os.trap({.interrupt})
    a = none
    tr = none
    var keys term.Raw = term.raw()!
    read_all(&&keys)!
