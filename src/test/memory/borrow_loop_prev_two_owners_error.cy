-- A statement that gives a local two owners in a loop is checked for each: the list that the loop borrows does not
-- hide another owner (N-46 relaxation review).
fn f():
    var d []str = {'d'.repeat(30)}
    var xs []str = {'a'.repeat(30), 'b'.repeat(30)}
    var prev ?&str = none
    for xs |&x|:
        d = {'e'.repeat(30)}
        if prev |p|:
            print(p.*)
        prev = if (x.len() > 100) x else &d[0]

f()

--cytest: error
--CompileError: `prev` gets a borrow of `d` in this loop that it did not hold when the loop began, and the loop uses `prev` again: the next iteration would use that borrow before the checker sees it. Declare `prev` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():11:16:
--        prev = if (x.len() > 100) x else &d[0]
--               ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
