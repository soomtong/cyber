use hash

_ = hash.hmac(.blake3, 'key', 'msg')

--cytest: panic
--panic: HMAC is not defined for BLAKE3, which has a keyed mode of its own.
--
--[trace]
--hash:198:9 hmac:
--        panic('HMAC is not defined for BLAKE3, which has a keyed mode of its own.')
--        ^
--hash:185:12 hmac:
--    return hmac(alg, key.to_bytes(), msg.to_bytes())
--           ^
--@MainPath():3:5 main:
--_ = hash.hmac(.blake3, 'key', 'msg')
--    ^
