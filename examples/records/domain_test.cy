-- Tests of the domain rules of this directory. No input, no output, no files.
use library './library.cy'
use test
use time

-- The result `res` must be the error `exp`.
fn eq_err(exp error, res %E!%T):
    _ = res !else |err|:
        var got error = err
        test.eq(exp, got)
        return
    test.fail('expected %{exp}, found a value')

fn day(text str) -> time.Date:
    return time.parse_date(text) !else panic('not a date')

ann, ben := library.MemberId{'ann'}, library.MemberId{'ben'}
dune, hobbit := library.BookId{'dune'}, library.BookId{'hobbit'}
lib := library.Library{
    books: Map[library.BookId, library.Book]{(dune): {title: 'Dune', copies: 1}, (hobbit): {title: 'The Hobbit', copies: 2}},
    loans: {},
    fines: Map[library.MemberId, library.Cents]{},
}

-- One copy goes to one member, for 14 days.
test.eq(day('2026-01-15'), lib.borrow(day('2026-01-01'), ann, dune)!)
eq_err(error.AlreadyHas, lib.borrow(day('2026-01-01'), ann, dune))
eq_err(error.NoCopyLeft, lib.borrow(day('2026-01-01'), ben, dune))
eq_err(error.NoSuchBook, lib.borrow(day('2026-01-01'), ben, library.BookId{'emma'}))

-- A loan is renewed once, and not when it is late.
test.eq(day('2026-01-29'), lib.renew(day('2026-01-15'), ann, dune)!)
eq_err(error.RenewedOnce, lib.renew(day('2026-01-16'), ann, dune))
_ = lib.borrow(day('2026-01-01'), ben, hobbit)!
eq_err(error.Late, lib.renew(day('2026-01-16'), ben, hobbit))

-- Two days late cost 50 cents, and the book can go out again.
test.eq(2, lib.give_back(day('2026-01-31'), ann, dune)!)
test.eq(library.Cents{50}, lib.fines[ann])
eq_err(error.NotBorrowed, lib.give_back(day('2026-01-31'), ann, dune))
_ = lib.borrow(day('2026-01-31'), ben, dune)!
