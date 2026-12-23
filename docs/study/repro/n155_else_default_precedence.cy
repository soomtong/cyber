-- N-155 (fixed after 0.5.14: the message shows the parentheses): the error for `m.get(w) + 1` says to give a default with `?else`. Written as it says, the `+ 1` joins the default.
m := Map[str, int]{}
for {'a', 'b', 'a'} |w|: m[w] = m.get(w) ?else 0 + 1
print(m['a'])       -- 1
for {'a', 'b', 'a'} |w|: m[w] = (m.get(w) ?else 0) + 1
print(m['a'])       -- 3
