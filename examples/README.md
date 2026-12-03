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
- [tile_cost.cy](tile_cost.cy) - Works out what the tile for a floor costs from its width, length and price per m², with money in cents (`float.fmt({places=2})`).
- [mortgage.cy](mortgage.cy) - Works out the monthly payment of a mortgage, or how long a payment takes to pay it back, month by month in cents.
- [change.cy](change.cy) - Works out the change for a purchase and the fewest US bills and coins that make it up, from a `const` table of pieces.
- [binary.cy](binary.cy) - Converts whole numbers from binary to decimal and back with `int.parse(s, .bin)` and `n.fmt(.bin)`.
- [units.cy](units.cy) - Converts a value between units of length, mass, volume, temperature and time from a `const` table, printed to 6 significant digits (`float.fmt({digits=6})`).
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
