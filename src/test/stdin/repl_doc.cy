-- The manual of the CLI is printed by `cli.repl_doc` and by `.doc` of a REPL that a script starts (N-271). Run by
-- step 15 of `src/tools/verify.sh` with `.doc --api test` and `.exit` on stdin.
use cli

cli.repl_doc('--api test')
cli.repl()
