-- A return type without `->` says the fix.
fn main() !void:
    print(1)

--cytest: error
--ParseError: A return type comes after `->`: write `-> !void:`.
--
--@MainPath():2:11:
--fn main() !void:
--          ^
--
