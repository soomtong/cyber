use meta

--| Utilities for testing.
--| Sample usage:
--| ```cy
--| use test
--| 
--| a := 123 + 321
--| test.eq(444, a)
--| ```

--| Panics if `pred` is `false`.
fn assert(pred bool):
    if !pred:
        panic('Expected `true`, found `false`.')

--| Panics if the two values are not equal.
fn eq(exp %T, act T):
    if exp != act:
        panic('Expected `%{exp}`, found `%{act}`.')

fn eq_type(exp type, act type):
    if exp != act:
        meta.error('Expected `' + type.name(exp) + '`, found `' + type.name(act) + '`.')

--| This will be deprecated once `eq_span` can accept `AsSpan[%T]`.
fn eq_slice(exp []%T, act []T):
    eq_span(exp.span(), act.span())

--| Panics unless the two spans have the same length and equal elements.
fn eq_span(exp [&const]%T, act [&const]T):
    if exp.len() != act.len():
        fail('The lengths differ: expected %{exp.len()}, found %{act.len()}.')
    for exp |i, elem|:
        if elem != act[i]:
            fail('Expected %{elem}, found %{act[i]}.\nAt element %{i}.')

--| Panics if the two numbers differ by 1e-5 or more.
fn eq_near(exp float, act float):
    eq_near(exp, act, 1e-5)

fn eq_near(exp float, act float, epsilon float):
    if (exp - act).abs() >= epsilon:
        fail('Expected `%{exp}` within `%{epsilon}`, found `%{act}`.')

fn fail():
    panic('AssertError')

fn fail(msg str):
    panic('AssertError: ' + msg)
    