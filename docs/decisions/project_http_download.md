# HTTP 응답을 파일로: `http.download`

2026-12-07. API 빈틈 검토 2순위의 "HTTP 응답 스트리밍"이다. 지금 `http.request`는 본문 전체를 `[]byte`로 메모리에
담는다. 수백 MB 파일을 받는 스크립트는 그만큼 메모리를 쓰고, 받는 도중에 손댈 수 없다.

## 비교

| | 파일로 받기 | 조각으로 읽기 |
| --- | --- | --- |
| Python | `urllib.request.urlretrieve(url, path)`, `shutil.copyfileobj(resp, f)` | `resp.read(n)`, requests `iter_content` |
| Go | `io.Copy(f, resp.Body)` | `resp.Body`(`io.Reader`) |
| Node | `pipeline(res.body, fs.createWriteStream(p))` | `for await (const chunk of res.body)` |
| Rust reqwest | `copy(&mut resp, &mut f)` | `resp.chunk().await`, `bytes_stream` |
| curl | `curl -o path`(`--fail`가 없으면 오류 페이지도 씀) | |
| Zig std | `Response.reader` → 파일 `Writer` | `Response.reader` |

## 결정

- 먼저 `http.download(url, path[, opts]) -> Error!Response`를 만든다. 큰 다운로드가 가장 흔한 필요다. 본문을 64 KiB
  버퍼로 파일에 흘려 메모리는 조각 하나만 쓴다.
  - 2xx 응답의 본문만 파일에 쓴다. 다른 상태(404, 500)는 지금처럼 `Response.body`에 담고 파일은 건드리지 않는다. curl의
    `-o`처럼 오류 페이지를 파일에 쓰면 스크립트가 받은 줄 안다.
  - `path` 옆에 `.cyber-<난수>.part`를 `exclusive`로 만들어 쓰고, 끝나면 `path`로 이름을 바꾼다. 실패(끊김, 시간 제한,
    길이 불일치, 디스크 부족)하면 이 파일을 지우고, `path`는 그대로다. 지우기는 취소에서 보호한다. 고정 이름
    `path.part`는 버렸다. 같은 `path`로 동시에 받으면 섞이고, 그 자리의 symlink를 따라가 다른 파일을 덮을 수 있다.
  - `path`가 일반 파일이 아니면(장치 · 파이프 · symlink) 요청 전에 `InvalidArgument`, 디렉터리면 `IsADirectory`다.
    rename은 `/dev/null`을 일반 파일로 바꿔 버린다(root에서). curl `-o`는 대상에 직접 쓰지만, 부분 파일을 남기지 않는
    쪽을 골랐다.
  - 204처럼 본문이 없는 2xx는 파일을 만들지 않는다.
  - 시간이 다 된 순간 요청이 끝나 rename까지 했으면 `TimedOut`이 아니라 그 응답을 돌려준다(`withTimeout`).
  - `gzip` 등 `Content-Encoding`은 `request`처럼 풀어서 쓴다. 2xx의 `Response.body`는 비어 있고, `Response.size`가 쓴
    바이트 수다.
- `io.Reader`로 조각 읽기(Go `resp.Body`)는 미룬다. 요청은 시간 제한을 위해 `http`의 `Io.Threaded` 태스크에서 시간과
  경주하며 돈다. 그 연결을 스크립트의 여러 호출에 걸쳐 살려 두려면 핸들의 lifetime, 취소, `spawn` 보내기를 새로 정해야
  한다. 줄 단위로 읽어야 하는 것(SSE, NDJSON)이 생기면 그때 본다.
