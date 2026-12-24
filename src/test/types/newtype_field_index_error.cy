type UserId(int)

u := UserId{5}
_ = u.1

--cytest: error
--ParseError: Expected a name.
--
--@MainPath():4:7:
--_ = u.1
--      ^
--
