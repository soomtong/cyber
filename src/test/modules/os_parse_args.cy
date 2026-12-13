use os
use t 'test'

-- `-name` and `-name=value` are options of `opts`. The other arguments go to `rest` in order.
a := os.parse_args({'min', 'dry'}, {'s.cy', '-min=3', 'x', '-dry', 'y'})
t.eq('3', a.get('min').?)
t.eq(true, a.contains('dry'))
t.eq('', a.at('dry'))
t.eq_slice([]str{'s.cy', 'x', 'y'}, a.rest)

-- `--` ends the options: what follows goes to `rest` as it is, `--` too.
b := os.parse_args({'dry'}, {'s.cy', '-dry', '--', '-dry', '-x', '--'})
t.eq(1, b.get_all('dry').len())
t.eq_slice([]str{'s.cy', '-dry', '-x', '--'}, b.rest)

-- `-` alone, a negative number and an empty argument are arguments.
c := os.parse_args({}, {'s.cy', '-', '-5', '-.5', '-1e3', ''})
t.eq_slice([]str{'s.cy', '-', '-5', '-.5', '-1e3', ''}, c.rest)
-- `-inf`, `-nan` and `-0x1p3` parse as floats but are no numbers of a command line: after `--` they are arguments.
c2 := os.parse_args({}, {'--', '-inf'})
t.eq_slice([]str{'-inf'}, c2.rest)

-- A declared option that looks like a number is an option (`-6` for IPv6).
d := os.parse_args({'6'}, {'s.cy', '-6', '-4'})
t.eq(true, d.contains('6'))
t.eq_slice([]str{'s.cy', '-4'}, d.rest)

-- A repeated option keeps every value in order.
e := os.parse_args({'I'}, {'s.cy', '-I=a', '-I=b'})
t.eq_slice([]str{'a', 'b'}, e.get_all('I'))

--cytest: pass
