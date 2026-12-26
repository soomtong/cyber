use test

-- `places` gives that many digits after the point.
test.eq(1234.5.fmt({places: 2}), '1234.50')
test.eq(3.0.fmt({places: 0}), '3')
test.eq(0.5.fmt({places: 3}), '0.500')
test.eq((-0.004).fmt({places: 2}), '-0.00')
test.eq(1e21.fmt({places: 1}), '1000000000000000000000.0')

-- It rounds the digits that `fmt()` shows, half away from zero.
test.eq(2.675.fmt({places: 2}), '2.68')
test.eq(1.005.fmt({places: 2}), '1.01')
test.eq(0.125.fmt({places: 2}), '0.13')
test.eq(9.995.fmt({places: 2}), '10.00')
test.eq((-2.5).fmt({places: 0}), '-3')

-- Without `places`, the digits are those of `fmt()`.
test.eq(0.1.fmt({}), '0.1')
test.eq(3.0.fmt({}), '3.0')

-- `sep` groups the digits before the point only.
test.eq(1234567.891.fmt({places: 2, sep: ','}), '1,234,567.89')
test.eq((-1234567.25).fmt({sep: ','}), '-1,234,567.25')
test.eq(999.999.fmt({places: 2, sep: ','}), '1,000.00')
test.eq(0.123456.fmt({sep: ','}), '0.123456')
test.eq(1234.5.fmt({places: 1, sep: '_'}), '1_234.5')

-- `width` and `pad` work as for integers; a `0` pad goes after the sign.
test.eq(4.5.fmt({places: 2, width: 8}), '    4.50')
test.eq((-4.5).fmt({places: 2, pad: '0', width: 8}), '-0004.50')
test.eq(1234.5.fmt({places: 2, sep: ',', width: 10, pad: '*'}), '**1,234.50')

-- Infinity and NaN keep their names.
test.eq((1.0 / 0.0).fmt({places: 2, sep: ','}), 'inf')
test.eq((-1.0 / 0.0).fmt({places: 2}), '-inf')

-- f32 rounds its own digits.
test.eq((as[f32] 0.1).fmt({places: 3}), '0.100')
test.eq((as[f32] 1234.5).fmt({places: 1, sep: ','}), '1,234.5')


-- `digits` keeps the most significant digits, rounded half away from zero. Zeros at the end of the fraction are dropped
-- down to `.0`. A number whose first digit is `digits` or more places before the point, or 5 or more after it, gets an
-- exponent, as Python's `g` does.
test.eq(3.1068559611866697.fmt({digits: 6}), '3.10686')
test.eq(0.000000621371192237334.fmt({digits: 6}), '6.21371e-7')
test.eq(0.0001234.fmt({digits: 6}), '0.0001234')
test.eq(0.00001234.fmt({digits: 6}), '1.234e-5')
test.eq(45.359237.fmt({digits: 6}), '45.3592')
test.eq(37.0.fmt({digits: 6}), '37.0')
test.eq(1200.0.fmt({digits: 2}), '1.2e3')
test.eq(1200.0.fmt({digits: 4}), '1200.0')
test.eq(120.0.fmt({digits: 2}), '1.2e2')
test.eq(12.0.fmt({digits: 2}), '12.0')
test.eq(123456.789.fmt({digits: 6}), '123457.0')
test.eq(999999.5.fmt({digits: 6}), '1.0e6')
test.eq(9.96.fmt({digits: 2}), '10.0')
test.eq(2.675.fmt({digits: 3}), '2.68')
test.eq((1.0 / 3.0).fmt({digits: 3}), '0.333')
test.eq((-2.5).fmt({digits: 3}), '-2.5')
test.eq(0.0.fmt({digits: 3}), '0.0')
test.eq((-0.0).fmt({digits: 3}), '-0.0')
test.eq(1e21.fmt({digits: 1}), '1.0e21')
test.eq((-1.5e20).fmt({digits: 10}), '-1.5e20')
-- 17 digits are those of `fmt()`.
test.eq(0.1.fmt({digits: 17}), '0.1')
test.eq(5e-324.fmt({digits: 1}), '5.0e-324')
test.eq(1234567.0.fmt({digits: 3, sep: ','}), '1.23e6')
test.eq(1234567.0.fmt({digits: 10, sep: ','}), '1,234,567.0')
test.eq((-2.5).fmt({digits: 3, width: 8, pad: '0'}), '-00002.5')
test.eq((1.0 / 0.0).fmt({digits: 3}), 'inf')
test.eq((as[f32] 0.1).fmt({digits: 17}), '0.1')
test.eq((as[f32] 3.14159).fmt({digits: 3}), '3.14')
test.eq((as[f32] 1.5e20).fmt({digits: 4}), '1.5e20')

-- `exp: false` keeps the digits without an exponent.
test.eq(0.000000621371192237334.fmt({digits: 6, exp: false}), '0.000000621371')
test.eq(1e21.fmt({digits: 1, exp: false}), '1000000000000000000000.0')
test.eq(5e-324.fmt({digits: 1, exp: false}), '0.' + '0'.repeat(323) + '5')
test.eq(1234567.0.fmt({digits: 3, sep: ',', exp: false}), '1,230,000.0')

-- `exp: true` always writes an exponent: no `+` and no leading zeros, so the text reads back as a literal.
test.eq(1.5e20.fmt({exp: true}), '1.5e20')
test.eq(1e20.fmt({exp: true}), '1.0e20')
test.eq(2.5e-7.fmt({exp: true}), '2.5e-7')
test.eq(3.14159.fmt({exp: true}), '3.14159e0')
test.eq(0.0.fmt({exp: true}), '0.0e0')
test.eq(123456.789.fmt({digits: 3, exp: true}), '1.23e5')
test.eq(1.5e20.fmt({exp: true, width: 9}), '   1.5e20')
test.eq((1.0 / 0.0).fmt({exp: true}), 'inf')
-- With `places`, that many digits follow the point of the mantissa, zeros kept.
test.eq(1.5e20.fmt({places: 2, exp: true}), '1.50e20')
test.eq(2e20.fmt({places: 0, exp: true, sep: ','}), '2e20')
test.eq(1234.5.fmt({places: 2, exp: false}), '1234.50')
-- Without `exp` and `digits`, there is no exponent, as before.
test.eq(1e21.fmt({}), '1000000000000000000000.0')
test.eq(float(1.5e20.fmt({exp: true})), 1.5e20)

--cytest: pass
