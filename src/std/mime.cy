use path

--| Media types (MIME types) of files by their extension, for the `Content-Type` of a file that a server sends or that a
--| request uploads:
--| ```cy
--| use mime
--|
--| print(mime.from_path('site/index.html'))   --> text/html; charset=utf-8
--| print(mime.from_path('logo.PNG'))          --> image/png
--| print(mime.from_ext('.woff2'))             --> font/woff2
--| print(mime.from_path('data.bin'))          --> application/octet-stream
--| ```
--| About 88 common extensions are known: web pages and their assets, fonts, images, audio, video, archives, data and
--| office files. Text types have `; charset=utf-8`, as Go's `mime.TypeByExtension` and Bun's `file.type` give them,
--| so the result goes as it is into a header. The table is in the module, so every machine gives the same answer; the
--| system's `/etc/mime.types` is not read. `.ts` is left out, as TypeScript and MPEG transport streams share it.
--|
--| The module is like Go's `mime`, Python's `mimetypes` and Nim's `mimetypes`.

--| The type of a file by the extension of the last part of `p`, in any case: `from_path('a/index.HTML')` is
--| `text/html; charset=utf-8`. Another extension, or none, is `application/octet-stream`. `p` is a path, not a URL:
--| take the query and the fragment off first, since `/a.css?v=3` has the extension `.css?v=3`.
--|
--| A server that sends files that users uploaded also sends `X-Content-Type-Options: nosniff`, and should not send an
--| upload as `.html` or `.svg` from its own origin: those run scripts in the browser.
fn from_path(p str) -> str:
    return from_ext(path.ext(p))

--| The type of the extension `ext`, with or without its `.`, in any case: `from_ext('.png')` and `from_ext('PNG')` are
--| `image/png`. An unknown or empty extension is `application/octet-stream`.
fn from_ext(ext str) -> str:
    e := if (ext.starts_with('.')) ext[1..] else ext
    if e.len() == 0:
        return 'application/octet-stream'
    return switch e.lower():
        case 'html', 'htm' => 'text/html; charset=utf-8'
        case 'css' => 'text/css; charset=utf-8'
        case 'js', 'mjs', 'cjs' => 'text/javascript; charset=utf-8'
        case 'json', 'map' => 'application/json'
        case 'jsonl', 'ndjson' => 'application/x-ndjson'
        case 'webmanifest' => 'application/manifest+json'
        case 'txt', 'log', 'text' => 'text/plain; charset=utf-8'
        case 'md', 'markdown' => 'text/markdown; charset=utf-8'
        case 'csv' => 'text/csv; charset=utf-8'
        case 'tsv' => 'text/tab-separated-values; charset=utf-8'
        case 'xml' => 'application/xml'
        case 'rss' => 'application/rss+xml'
        case 'atom' => 'application/atom+xml'
        case 'ics' => 'text/calendar; charset=utf-8'
        case 'yaml', 'yml' => 'application/yaml'
        case 'toml' => 'application/toml'
        case 'wasm' => 'application/wasm'
        case 'pdf' => 'application/pdf'
        case 'zip' => 'application/zip'
        case 'gz', 'tgz' => 'application/gzip'
        case 'tar' => 'application/x-tar'
        case 'bz2' => 'application/x-bzip2'
        case 'xz' => 'application/x-xz'
        case 'zst' => 'application/zstd'
        case '7z' => 'application/x-7z-compressed'
        case 'png' => 'image/png'
        case 'jpg', 'jpeg' => 'image/jpeg'
        case 'gif' => 'image/gif'
        case 'webp' => 'image/webp'
        case 'avif' => 'image/avif'
        case 'svg' => 'image/svg+xml'
        case 'ico' => 'image/vnd.microsoft.icon'
        case 'bmp' => 'image/bmp'
        case 'tif', 'tiff' => 'image/tiff'
        case 'heic' => 'image/heic'
        case 'woff' => 'font/woff'
        case 'woff2' => 'font/woff2'
        case 'ttf' => 'font/ttf'
        case 'otf' => 'font/otf'
        case 'mp3' => 'audio/mpeg'
        case 'wav' => 'audio/wav'
        case 'ogg', 'oga', 'opus' => 'audio/ogg'
        case 'flac' => 'audio/flac'
        case 'm4a' => 'audio/mp4'
        case 'aac' => 'audio/aac'
        case 'weba' => 'audio/webm'
        case 'mp4', 'm4v' => 'video/mp4'
        case 'webm' => 'video/webm'
        case 'ogv' => 'video/ogg'
        case 'mov' => 'video/quicktime'
        case 'mkv' => 'video/x-matroska'
        case 'avi' => 'video/x-msvideo'
        case 'm3u8' => 'application/vnd.apple.mpegurl'
        case 'doc' => 'application/msword'
        case 'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
        case 'xls' => 'application/vnd.ms-excel'
        case 'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
        case 'ppt' => 'application/vnd.ms-powerpoint'
        case 'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation'
        case 'odt' => 'application/vnd.oasis.opendocument.text'
        case 'ods' => 'application/vnd.oasis.opendocument.spreadsheet'
        case 'epub' => 'application/epub+zip'
        case 'vtt' => 'text/vtt; charset=utf-8'
        case 'xhtml' => 'application/xhtml+xml'
        case 'jsonld' => 'application/ld+json'
        case 'geojson' => 'application/geo+json'
        case 'mpd' => 'application/dash+xml'
        case 'odp' => 'application/vnd.oasis.opendocument.presentation'
        case 'eot' => 'application/vnd.ms-fontobject'
        case 'jxl' => 'image/jxl'
        case 'heif' => 'image/heif'
        case 'apng' => 'image/apng'
        case 'rtf' => 'application/rtf'
        else => 'application/octet-stream'
