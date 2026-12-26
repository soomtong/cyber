-- Tests of the domain rules of this directory. The log is a few lines of text.
use log_stats './log_stats.cy'
use regex
use test

pattern := regex.compile(log_stats.LinePattern)!

fn request(pattern &regex.Regex, path str, status int, took str) -> log_stats.Request:
    line := '10.0.0.1 - - [21/Dec/2026:09:00:00 +0000] "GET %{path} HTTP/1.1" %{status} 100 "-" "curl"%{took}'
    return log_stats.Request.parse(pattern, line) ?else panic('not a request')

-- The query is not part of the path, and the time is there only when the log keeps it.
r := request(&pattern, '/a?q=1', 200, ' 0.5')
test.eq('/a', r.path)
test.eq(0.5, r.took.?)
test.eq(true, request(&pattern, '/a', 200, '').took == none)
test.eq(true, log_stats.Request.parse(&pattern, 'hello') == none)

test.eq(true, log_stats.StatusPrefix{'5'}.covers(&request(&pattern, '/', 502, '')))
test.eq(false, log_stats.StatusPrefix{'404'}.covers(&request(&pattern, '/', 400, '')))

-- The busiest group comes first, and a tie goes by name.
traffic := log_stats.Traffic{by: .path}
for {'/b', '/a', '/c', '/c'} |path|:
    traffic.add(&request(&pattern, path, 500, ''))
groups := traffic.busiest()
test.eq('/c /a /b', '%{groups[0].name} %{groups[1].name} %{groups[2].name}')
test.eq(2, groups[0].errors)
test.eq(4, traffic.hours[9])

test.eq(2.0, log_stats.percentile({1, 2, 3, 4}, 0.5))
test.eq(4.0, log_stats.percentile({1, 2, 3, 4}, 0.95))
