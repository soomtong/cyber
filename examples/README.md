In this directory, you'll find a collection of Cyber script examples.

You can find benchmark code compared with other languages [here](https://github.com/fubark/cyber/tree/master/test/bench).

Notable examples will be listed here:
- [asteroids.cy](https://github.com/fubark/ray-cyber/blob/master/examples/asteroids.cys) - The classic asteroids game.
- [cyber-tack](https://github.com/sts10/cyber-tack) - Tic tac toe with a Cyber tutorial.
- [snake.cy](https://github.com/fubark/ray-cyber/blob/master/examples/snake.cys) - The classic snake game ported from RayLib's game demo site.
- [calculator.cy](calculator.cy) - A simple calculator with trait based operators and `map`, `filter`, `fold` helpers.
- [fmt.cy](fmt.cy) - A source formatter for Cyber written in Cyber. A token-based sibling of the built-in `cyber fmt`.
- [commands.cy](commands.cy) - Runs other programs with `os.cmd`: pipes, input text, exit codes, files for the streams and a time limit.
- [stream_lines.cy](stream_lines.cy) - Reads the output of a running program a line at a time with `Cmd.start`, and stops it early.
- [build_log.cy](build_log.cy) - Keeps stdout and stderr together in their order with `Cmd.stderr_to_stdout`: lines, a log file and a pipe.
- [background_job.cy](background_job.cy) - Starts a server that keeps running with `Cmd.detach`, talks to it and stops it by its process id.
- [parallel_jobs.cy](parallel_jobs.cy) - Runs several commands at once with `Cmd.start`, keeps them in an `Array[os.Process]` and reports each exit code.
- [pi_digits.cy](pi_digits.cy) - Prints PI to the Nth decimal place with an integer spigot. The number comes from an argument, a prompt or a pipe (`os.input`).
- [e_digits.cy](e_digits.cy) - Prints e to the Nth decimal place with Sale's spigot, the sibling of `pi_digits.cy`.
- [fibonacci_sequence.cy](fibonacci_sequence.cy) - Prints the first N Fibonacci numbers, up to the 93 that fit in an `int` (one more overflows).
- [prime_factors.cy](prime_factors.cy) - Factors a number up to 10^12 into primes by trial division and prints it as a product of powers.
- [next_prime.cy](next_prime.cy) - Prints primes one at a time from a `generator fn` until you stop asking, or N of them from an argument.
- [tile_cost.cy](tile_cost.cy) - Works out what the tile for a floor costs from its width, length and price per m², with money in cents (`float.fmt({places: 2})`).
- [mortgage.cy](mortgage.cy) - Works out the monthly payment of a mortgage, or how long a payment takes to pay it back, month by month in cents.
- [change.cy](change.cy) - Works out the change for a purchase and the fewest US bills and coins that make it up, from a `const` table of pieces.
- [binary.cy](binary.cy) - Converts whole numbers from binary to decimal and back with `int.parse(s, .bin)` and `n.fmt(.bin)`.
- [units.cy](units.cy) - Converts a value between units of length, mass, volume, temperature and time from a `const` table, printed to 6 significant digits (`float.fmt({digits: 6})`).
- [alarm.cy](alarm.cy) - Rings after a while (`time.parse_duration('25m')`) or at a time of the day on the local clock, with a countdown at a terminal.
- [distance.cy](distance.cy) - Prints the great-circle distance between two cities or coordinates in km, mi or nmi by the haversine formula, and the bearing to set out on.
- [card_check.cy](card_check.cy) - Checks credit card numbers with the Luhn checksum, names the network from a `const` table of prefixes and gives the right last digit of a wrong number.
- [tax.cy](tax.cy) - Adds the VAT of a country, the sales tax of a US state or a given rate to a cost, exactly in cents with rates in thousandths of a percent.
- [factorial.cy](factorial.cy) - Prints n! with a loop and with recursion up to 20!, the last that fits in an `int`, and exactly past it by long multiplication in base 10^9.
- [complex.cy](complex.cy) - Adds, multiplies, negates and inverts complex numbers in separate functions, with subtraction and division made from pairs of them and operator methods that agree.
- [happy.cy](happy.cy) - Lists the first 8 happy numbers from a generator, or shows the path of each given number to 1 or round its cycle.
- [number_names.cy](number_names.cy) - Spells out any `int` in English, from `int.min` to `int.max`, and the digits after a point.
- [coin_flip.cy](coin_flip.cy) - Flips a coin as many times as asked, records each outcome as an enum that implements `Display`, and counts the heads, the tails and the longest run.
- [limit.cy](limit.cy) - Reads f(x) with a `peg` grammar and finds its limit at a number or at infinity from each side, extrapolating the steps toward the point.
- [fast_pow.cy](fast_pow.cy) - Computes a^b by squaring with one generic function for an `int`, a number of any size and a modulus, and counts the multiplications it saves.
- [collatz.cy](collatz.cy) - Counts the steps of the Collatz process from a generator, stops where 3n + 1 would leave the range of an `int`, and finds the start below 1,000,000 with the most steps.
- [sieve.cy](sieve.cy) - Finds every prime up to N, as far as 10^8, with a sieve of Eratosthenes that keeps a flag for each odd number only.
- [closest_pair.cy](closest_pair.cy) - Finds the closest pair of points by divide and conquer in O(n log n) and checks it against measuring every pair, for points from arguments, a pipe or a seeded `random` set.
- [sorting.cy](sorting.cy) - Sorts with merge sort and bubble sort, generic over the element with a `less` function, counts their comparisons and swaps and checks both against the built-in sort.
- [inverted_index.cy](inverted_index.cy) - Indexes the text files under a directory, or built-in samples, as a map from each word to where it is, and answers queries with words, phrases in quotes and `-word`, ranked by tf-idf.
- [connected.cy](connected.cy) - Builds a graph from a list of links and tells whether it is connected, by breadth-first search, and finds the strongly connected components of one-way links with Kosaraju's algorithm.
- [shortest_path.cy](shortest_path.cy) - Finds the shortest route between places of a road map with Dijkstra's algorithm and a `Heap`, or the distance from one place to every other.
- [spanning_tree.cy](spanning_tree.cy) - Finds a minimum spanning tree with Kruskal's algorithm and a union-find structure, and checks its weight against Prim's algorithm with a `Heap`.
- [euler_path.cy](euler_path.cy) - Finds an Eulerian path or cycle with Hierholzer's algorithm, or tells why there is none, for the bridges of Königsberg, a house drawn in one stroke or a given graph.
- [reverse.cy](reverse.cy) - Reverses text by its runes, so `é` and `세` stay whole, from arguments or a line at a time.
- [pig_latin.cy](pig_latin.cy) - Translates English into Pig Latin, moving `qu` as one, keeping a capital at the front and the punctuation where it was.
- [vowels.cy](vowels.cy) - Counts the vowels of text, in all and each one, from arguments or all of stdin.
- [palindrome.cy](palindrome.cy) - Tells whether text is a palindrome by its letters and digits in any script and case, and shows the longest palindrome in text that is not one.
- [word_count.cy](word_count.cy) - Counts the lines, words, runes and bytes of files or stdin as `wc` does, and lists the words used most.
- [ciphers.cy](ciphers.cy) - Encrypts and decrypts with the Caesar, Vigenère and Vernam ciphers, the last with a one-time pad from the secure random source, and cracks a Caesar shift by letter frequencies.
- [regex_query.cy](regex_query.cy) - Tries a regular expression on text, marks each match, lists the groups by number and name, and puts a caret under the place of a pattern that does not compile.
- [shapes.cy](shapes.cy) - Computes the area and perimeter of circles, rectangles, triangles and regular polygons, each a type with the trait `Shape`, held in one `[]^Dyn[Shape]` and listed by area.
- [vending_machine.cy](vending_machine.cy) - Runs a vending machine that takes coins, sells an item by its code and gives change from a cash box of few coins, refusing a sale it can not give change for, with an error set for each refusal.
- [matrix.cy](matrix.cy) - Adds, multiplies and transposes matrices and finds the determinant, the inverse and the solution of a linear system by Gauss-Jordan elimination, generic over `float` and an exact fraction type, with `m[r, c]` indexing.
- [family_tree.cy](family_tree.cy) - Builds a family tree from lines of people and parents and names how two people are related, from `grandmother` to `first cousin once removed`, by their nearest common ancestors.
- [library.cy](library.cy) - Keeps the loans of a small library from a dated log of borrows, returns and renewals, with due dates, a limit of books per member and fines for late returns.
- [linked_list.cy](linked_list.cy) - Builds a singly linked list of `?^Node[T]` links, reverses it, finds its middle with two cursors, sorts it by merge sort and drops repeats, all by relinking nodes.
- [binary_tree.cy](binary_tree.cy) - Counts words in a binary search tree, lists them in order with a stack cursor, finds a range of keys, removes nodes and draws the tree on its side.
- [trie.cy](trie.cy) - Completes words from a prefix with a trie of runes, ranking the completions by how many words go through each branch.
- [lru_cache.cy](lru_cache.cy) - Caches the last pages requested in a least recently used cache: a `Map` to the slot of each key and a doubly linked chain of slots by index.
- [ring_buffer.cy](ring_buffer.cy) - Keeps the last lines of its input in a ring buffer, as `tail` does, with the running average of the numbers they end in.
- [copy_tree.cy](copy_tree.cy) - Keeps a copy of a directory tree in step like `rsync -rt`: makes the directories, copies the new and changed files with their modification times, removes what the source dropped with `-delete`, tells what it would do with `-dry` and refuses two trees inside each other.
- [bulk_rename.cy](bulk_rename.cy) - Renames the files of a directory by a regular expression and a template with groups and `#` numbers, shows the plan first and refuses one that would put two files on a name, and renames in two steps with `os.rename_new`, so that files can take names that others leave and a clash it could not foresee puts every file back.
- [tree_size.cy](tree_size.cy) - Tells how much space a directory tree takes like `du -d1 | sort -h`, with a thread per subdirectory down to `-split` levels: `s.spawn` in a `scope` block per directory, results added up inside the block, and a `-timeout` on a `Scope` that cancels the whole scan where the threads wait.
- [dup_finder.cy](dup_finder.cy) - Finds files with the same contents like `fdupes`: groups by size, hashes only the files that share one, a piece at a time with `Wyhash`, compares the bytes of those whose hashes agree, counts hard links once and shows the groups with the most wasted space first.
- [whois.cy](whois.cy) - Looks up who holds a domain name, an IP address or an AS number like `whois`: asks IANA on TCP port 43 and follows each `refer:`, `whois:`, `Registrar WHOIS Server:` and `ReferralServer:` to the next server, showing each answer as it comes, with a demo against two pretend servers on threads of their own.
- [port_scanner.cy](port_scanner.cy) - Finds the open TCP ports of a host like `nmap -sT`: shares a list of ports and ranges out among threads, sorts them into open, closed and filtered by how the connection goes, shows the greeting of servers that speak first, with control characters escaped, and names the well-known services. More threads than CPUs can wait on the network at once.
- [site_checker.cy](site_checker.cy) - Checks that web sites answer like a small uptime monitor: gets a list of URLs from the arguments or a file, all at once on threads of `spawn`, and shows the status, the time and each redirect on the way, marking slow and down sites and exiting with 1 when one is down, with a demo against a pretend web server.
- [sensor_gateway.cy](sensor_gateway.cy) - Serves the values of CoAP sensors over HTTP as JSON: observes each sensor with `coap.observe`, reads its CBOR, and shares the last states between the watchers and the handler of `http_server.serve` on one thread. Without arguments it runs with two pretend sensors.
- [api_cache.cy](api_cache.cy) - Puts a cache and a rate limit in front of a slow JSON API: keeps the answers of the upstream in Redis for `-ttl` seconds, lets each client make `-limit` requests a minute with a transaction of `SET NX`, `INCR` and `TTL`, takes a connection from a `redis.Pool` for each step of a handler of `http_server.serve`, and goes on without both while Redis is down. Without `-upstream` it runs against a pretend upstream and needs a Redis server.
- [tasks_api.cy](tasks_api.cy) - A JSON API over PostgreSQL: lists, makes, changes and deletes tasks, borrows a connection from a `pg.Pool` for each request of `http_server.serve`, answers every error as JSON (400 with where the body went wrong, 404, 405, 422, 503 while the database does not answer, with the SQLSTATE in the log) and has a `/health` for the proxy. It reads `DATABASE_URL`. Without `-listen` it makes the requests that a client would and needs a PostgreSQL server.
- [ip_country.cy](ip_country.cy) - Finds the country that an IP address or the addresses of a name are registered in: downloads the daily statistics files of the five regional internet registries at once, keeps the ranges they gave out, joins neighbors of the same country, caches them for a week in `os.cache_dir()`, and finds an address by a binary search over `net.IpAddr` ranges; private and link-local networks are named, with a demo against two pretend registries.
- [monads.cy](monads.cy) - Writes monads without higher-kinded types: the bind of `?T` and `!T` with `?else` and `!`, a list monad from a generic function, a `Writer[T]` whose `bind` infers the next type, and one `sequence` for options, lists and results through an enum that names the type constructor.
- [parser_monad.cy](parser_monad.cy) - Reads a sum such as `12+30` with a parser monad: a `Parser[T]` that holds a closure from the text and a position to the next step, combined with `bind`, `map` and `or_else`.
- [typed_errors.cy](typed_errors.cy) - Shows what the types check before a run: closed error sets and their union in an evaluator of a recursive choice type, a higher-order function that infers the error set, a door whose state is in its type, and lengths and times that take only the operators that keep their units.
- [table_convert.cy](table_convert.cy) - Converts a table between CSV, TSV, JSON, JSON Lines and TOON: a CSV cell becomes a number or a `bool` only when it is written as JSON writes one, objects in a row spread over dotted columns, and `-cols=` picks and orders the columns.
- [log_stats.cy](log_stats.cy) - Sums up web server access logs a line at a time: the requests by status and hour, and the busiest paths, addresses, agents or days with their errors, bytes and the median and 95th percentile of the time they took, with a demo on a log from a seeded `random`.
- [table_join.cy](table_join.cy) - Joins two CSV tables on a column with a hash join, keeps the rows without a match with `-left`, and sums up the rows by group like `GROUP BY` of SQL, with exact decimal sums from a small `Decimal` type.
- [text_diff.cy](text_diff.cy) - Shows how two text files differ like `diff -u`: the fewest lines to remove and add by Myers' algorithm, hunks with `-U=` lines of context, `-b` and `-i` to ignore spaces and case, `-p` for the function each hunk is in, `\ No newline at end of file`, and the exit status of `diff` for scripts.
- [json_query.cy](json_query.cy) - Picks out and reshapes parts of JSON with a small part of the language of `jq`: paths, `.[]`, slices, `|`, `,`, comparisons, objects and arrays built from the input, and `select`, `map`, `sort_by`, `group_by` and other functions, read by a `peg` grammar whose named captures are the tree that it walks. It reads one value or JSON Lines and gives `jq`'s exit status.
- [csv_check.cy](csv_check.cy) - Checks a CSV table against a schema in TOML: the kind of each column, required and unique cells, bounds, lengths, a pattern and a list of allowed values. The schema is read into ready checks first, so a mistake in it is reported before the table is read, and the problems come one on a line or as JSON Lines.
- [col_stats.cy](col_stats.cy) - Sums up the number columns of a CSV or TSV table like `datamash` or the `describe` of pandas: count, missing cells, mean and standard deviation by Welford's method, quartiles interpolated as NumPy does, the same for each value of a `-by=` column, and a histogram as wide as the terminal with eighth blocks at the ends of the bars.

## Domain versions by category

The directories below hold second versions of some of the examples above. They do the same as the originals, but are written around the domain:

- The types and functions of the domain come first and say its rules. They do not print, read or wait. What can go wrong is an error set or a choice with a name for each case.
- Reading (text to domain values) and words (domain values to text) are functions without effects too.
- The disk, the network, the clock and the terminal are used in the last sections of a file, by a program that joins the parts.

`task test:examples` runs each version beside its original on the same input and compares what they print and leave behind. The `domain_test.cy` of a category tests the rules without any input or output.

| Category | Example | What the domain says |
| --- | --- | --- |
| money | [account.cy](money/account.cy) ([original](account.cy)) | A withdrawal takes an account and gives the next one, or `InsufficientFunds`. |
| money | [vending_machine.cy](money/vending_machine.cy) ([original](vending_machine.cy)) | `Coin` · `CashBox` · `Machine`: a command is read into a choice, and the machine answers with a `Sale` or a `SaleError`. |
| money | [tax.cy](money/tax.cy) ([original](tax.cy)) | `Cents` and `Rate` cannot be mixed up, and a `Region` makes a `Bill`. |
| money | [mortgage.cy](money/mortgage.cy) ([original](mortgage.cy)) | A `Mortgage` gives a `Schedule`, or says that it `NeverShrinks`. |
| money | [change.cy](money/change.cy) ([original](change.cy)) | `settle` ends in change or in what is short. |
| money | [card_check.cy](money/card_check.cy) ([original](card_check.cy)) | A `CardNumber` is private, so only `CardNumber.parse` makes one. |
| records | [library.cy](records/library.cy) ([original](library.cy)) | A log line is a `Request`, and the library answers with a `Receipt` or a `LoanError`. |
| records | [family_tree.cy](records/family_tree.cy) ([original](family_tree.cy)) | A `Kinship` is worked out from generations, and the word for it is chosen later. |
| measure | [units.cy](measure/units.cy) ([original](units.cy)) | A `Quantity` goes to another unit, or fails with `OtherDimension` or `BelowAbsoluteZero`. |
| measure | [distance.cy](measure/distance.cy) ([original](distance.cy)) | A `Point` is on the Earth, and a `Journey` that stays has no heading. |
| measure | [alarm.cy](measure/alarm.cy) ([original](alarm.cy)) | How long to wait is worked out from a time that is an argument, so it is tested without a clock. |
| files | [bulk_rename.cy](files/bulk_rename.cy) ([original](bulk_rename.cy)) | `review` turns a plan into a `SafePlan`, the only thing that `apply` takes. |
| files | [dup_finder.cy](files/dup_finder.cy) ([original](dup_finder.cy)) | The questions to the disk come in as functions, so a test answers them from memory. |
| files | [copy_tree.cy](files/copy_tree.cy) ([original](copy_tree.cy)) | `decide` names the `Step` for each entry, and `carry_out` is left out with `-dry`. |
| network | [site_checker.cy](network/site_checker.cy) ([original](site_checker.cy)) | `health` judges an `Answer`: up, slow or down. |
| network | [port_scanner.cy](network/port_scanner.cy) ([original](port_scanner.cy)) | A `State` holds what goes with it, and `judge` says what a failed connection means. |
| network | [whois.cy](network/whois.cy) ([original](whois.cy)) | A `Trail` decides whether to follow a referral. |
| network | [ip_country.cy](network/ip_country.cy) ([original](ip_country.cy)) | `Registrations` are always sorted and joined, so the search can rely on it. Each thread reads its file and returns a `Delivery`. |
| data | [log_stats.cy](data/log_stats.cy) ([original](log_stats.cy)) | `Traffic` adds up `Request` values, wherever the lines come from. |
| data | [csv_check.cy](data/csv_check.cy) ([original](csv_check.cy)) | A `Kind` holds only the checks that make sense for it, and a cell breaks one with a `Fault`. |
| data | [col_stats.cy](data/col_stats.cy) ([original](col_stats.cy)) | A `Sample` gives a `Summary` or a `Histogram`, and what is not known is `none`. |
| data | [table_join.cy](data/table_join.cy) ([original](table_join.cy)) | Columns are looked up first, so `join` cannot fail, and a `Sum` is exact or refused. |
| data | [table_convert.cy](data/table_convert.cy) ([original](table_convert.cy)) | Every `Format` is read into one `Table` and written from it. |
