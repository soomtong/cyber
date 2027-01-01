use random
print(random.uuid5('6ba7b810-9dad-11d1-80b4-00c04fd430cX', 'a'))

--cytest: panic
--panic: Expected a UUID of 36 characters, such as `random.ns_dns`, for the namespace.
--
--[trace]
--random:295:39 uuid5:
--    ns := uuid_bytes(namespace) ?else panic('Expected a UUID of 36 characters, such as `random.ns_dns`, for the namespace.')
--                                      ^
--@MainPath():2:7 main:
--print(random.uuid5('6ba7b810-9dad-11d1-80b4-00c04fd430cX', 'a'))
--      ^
