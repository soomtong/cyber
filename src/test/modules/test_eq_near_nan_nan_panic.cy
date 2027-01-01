-- A NaN is not near a NaN either (N-270).
use t 'test'
use math

t.eq_near(math.nan, math.nan)

--cytest: panic
--panic: AssertError: Expected `nan` within `0.00001`, found `nan`.
--
--[trace]
--test:93:5 fail:
--    panic('AssertError: ' + msg)
--    ^
--test:87:9 eq_near:
--        fail('Expected `%{exp}` within `%{epsilon}`, found `%{act}`.')
--        ^
--test:79:5 eq_near:
--    eq_near(exp, act, 1e-5)
--    ^
--@MainPath():5:1 main:
--t.eq_near(math.nan, math.nan)
--^
