use hash

_ = hash.pbkdf2(.sha256, 'password', 'salt', 0, 32)

--cytest: panic
--panic: Expected 1 to 4294967295 rounds, found 0.
--
--[trace]
--hash:222:9 pbkdf2:
--        panic('Expected 1 to 4294967295 rounds, found %{rounds}.')
--        ^
--hash:211:12 pbkdf2:
--    return pbkdf2(alg, password.to_bytes(), salt.to_bytes(), rounds, length)
--           ^
--@MainPath():3:5 main:
--_ = hash.pbkdf2(.sha256, 'password', 'salt', 0, 32)
--    ^
