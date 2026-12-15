-- N-80: the left `Name` of `Name + cat(Name, rename())` is read after the call, which changes the global. An `int`
-- global is read before. Tree and MIR paths alike.
global Name str = 'a'

fn cat(a str, b int) -> str:
    return a + '%{b}'

fn rename() -> int:
    Name = 'zzz'
    return 3

fn t():
    Name = Name + cat(Name, rename())
    print(Name)  -- 'zzza3', expected 'aa3'

t()
