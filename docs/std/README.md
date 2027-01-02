# Standard modules

One page for each module of `std`: what it is for, what goes wrong, and programs that use it. `use <module>` imports
one. Nothing needs to be installed.

A page is the entry point. [The manual](../docs.md#modules) explains a task at length, and `cyber doc --api <module>`
prints every signature.

## Files and processes

| Module | For |
| --- | --- |
| [os](os.md) | Files, directories, processes, environment, arguments, stdin and signals. |
| [io](io.md) | Buffered readers, line scanners and other streams. |
| [path](path.md) | Joining and splitting file paths. |
| [glob](glob.md) | Finding files by a wildcard pattern. |
| [term](term.md) | Terminal colors and the width of text on the screen. |
| [cli](cli.md) | A REPL or a VM inside a script. It does not parse arguments. |

## Network

| Module | For |
| --- | --- |
| [http](http.md) | HTTP and HTTPS requests. |
| [http_server](http_server.md) | An HTTP/1.1 server. |
| [net](net.md) | TCP, UDP, Unix sockets, DNS and IP addresses. |
| [url](url.md) | Parsing and building URLs. |
| [coap](coap.md) | CoAP clients and servers for constrained devices. |
| [redis](redis.md) | A Redis and Valkey client, RESP3 and RESP2. |
| [postgres](postgres.md) | A PostgreSQL client over the wire protocol, with pools and TLS. |
| [mysql](mysql.md) | A MySQL and MariaDB client over the wire protocol, with TLS. |
| [sqlite](sqlite.md) | SQLite built in, with the API of `postgres` and `mysql`. |
| [pool](pool.md) | The bookkeeping of a connection pool, for a module that lends connections to fibers. |
| [tls](tls.md) | TLS client sessions over bytes, for protocols that turn private midway. |
| [retry](retry.md) | Trying again after a failure, with waits. |

## Data formats

| Module | For |
| --- | --- |
| [json](json.md) | JSON and JSON Lines. |
| [toml](toml.md) | TOML configuration files. |
| [xml](xml.md) | XML: a tree, short paths, events, and writing, with no DTD. |
| [toon](toon.md) | TOON, a compact text format for data. |
| [csv](csv.md) | CSV and TSV tables. |
| [cbor](cbor.md) | CBOR, a binary format. |
| [binary](binary.md) | Integers and floats inside bytes. |
| [compress](compress.md) | gzip, zlib, deflate, and reading zstd and xz. |
| [archive](archive.md) | tar, tar.gz and zip both ways, tar.zst and tar.xz for reading, with safe `extract`. |
| [encoding](encoding.md) | Base64, hex and HTML escapes. |
| [mime](mime.md) | Media types of files by their extension. |
| [hash](hash.md) | Digests, HMAC and checksums. |
| [crypto](crypto.md) | Encryption, signatures, password hashes and HKDF. |
| [semver](semver.md) | Semantic versions and npm version ranges. |
| [diff](diff.md) | Differences of texts and lists, unified patches. |
| [log](log.md) | Leveled and structured logs: text or JSON Lines, to stderr, stdout or a file. |

## Text

| Module | For |
| --- | --- |
| [regex](regex.md) | Regular expressions. |
| [peg](peg.md) | Parsing expression grammars, for input that a regular expression cannot read. |

## Numbers, time and tests

| Module | For |
| --- | --- |
| [math](math.md) | Mathematical functions and constants. |
| [numeric](numeric.md) | Arrays of numbers in one or two dimensions. |
| [random](random.md) | Random numbers, choices and shuffles. |
| [time](time.md) | Clocks, durations, dates and time zones. |
| [cron](cron.md) | Cron expressions: the next matching time, and waits for it. |
| [dns](dns.md) | DNS queries: MX, TXT, SRV, CNAME, NS and reverse names. |
| [websocket](websocket.md) | WebSocket clients over `ws://` and `wss://`. |
| [test](test.md) | Assertions, a runner of named cases and benchmarks. |
