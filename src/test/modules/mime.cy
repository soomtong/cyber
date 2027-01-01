use mime
use t 'test'

-- The extension decides, in any case, with `charset=utf-8` for text.
t.eq('text/html; charset=utf-8', mime.from_path('index.html'))
t.eq('text/html; charset=utf-8', mime.from_path('site/INDEX.HTM'))
t.eq('text/css; charset=utf-8', mime.from_path('/static/app.css'))
t.eq('text/javascript; charset=utf-8', mime.from_path('app.mjs'))
t.eq('application/json', mime.from_path('data.json'))
t.eq('application/x-ndjson', mime.from_path('events.jsonl'))
t.eq('text/plain; charset=utf-8', mime.from_path('notes.txt'))
t.eq('text/csv; charset=utf-8', mime.from_path('table.csv'))
t.eq('image/png', mime.from_path('logo.PNG'))
t.eq('image/jpeg', mime.from_path('photo.jpeg'))
t.eq('image/svg+xml', mime.from_path('icon.svg'))
t.eq('font/woff2', mime.from_path('font.woff2'))
t.eq('application/wasm', mime.from_path('app.wasm'))
t.eq('application/pdf', mime.from_path('report.pdf'))
t.eq('video/mp4', mime.from_path('clip.mp4'))
t.eq('audio/mpeg', mime.from_path('song.mp3'))
-- The last extension counts.
t.eq('application/gzip', mime.from_path('logs.tar.gz'))
t.eq('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', mime.from_path('q1.xlsx'))
-- No extension, a dot file, a directory with a dot and an unknown extension are bytes.
t.eq('application/octet-stream', mime.from_path('Makefile'))
t.eq('application/octet-stream', mime.from_path('.bashrc'))
t.eq('application/octet-stream', mime.from_path('v1.2/README'))
t.eq('application/octet-stream', mime.from_path('file.'))
t.eq('application/octet-stream', mime.from_path('data.bin'))
t.eq('application/octet-stream', mime.from_path(''))

-- The additions for sites: subtitles, JSON-LD, DASH.
t.eq('text/vtt; charset=utf-8', mime.from_path('subs/en.vtt'))
t.eq('application/ld+json', mime.from_path('meta.jsonld'))
t.eq('application/dash+xml', mime.from_path('stream.mpd'))
-- A query is not taken off: pass a path.
t.eq('application/octet-stream', mime.from_path('/a.css?v=3'))
-- from_ext takes the extension with or without its dot.
t.eq('image/png', mime.from_ext('.png'))
t.eq('image/png', mime.from_ext('PNG'))
t.eq('application/octet-stream', mime.from_ext('.'))
t.eq('application/octet-stream', mime.from_ext(''))
t.eq('application/octet-stream', mime.from_ext('ts'))

--cytest: pass
