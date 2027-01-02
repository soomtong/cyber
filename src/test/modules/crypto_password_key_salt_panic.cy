use crypto

_ = crypto.password_key('pw', []byte{1, 2, 3})

--cytest: panic
--panic: Expected a salt of at least 8 bytes, found 3.
--
--[trace]
--crypto:279:9 password_key:
--        panic('Expected a salt of at least 8 bytes, found %{salt.len()}.')
--        ^
--crypto:271:12 password_key:
--    return password_key(password, salt, {})
--           ^
--@MainPath():3:5 main:
--_ = crypto.password_key('pw', []byte{1, 2, 3})
--    ^
