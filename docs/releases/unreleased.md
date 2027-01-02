# 0.5.18 이후 변경 (미릴리스)

0.5.18(2026-12-30) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 설치

- Windows 설치 프로그램 `cyber-windows-x64-setup.exe`를 릴리스에 더한다. `C:\Program Files\cyberscript`에 설치하고 시스템 PATH에
  더한다(`docs/decisions/project_windows_installer.md`).
- Windows zip과 설치 프로그램에 언어 서버 `cyber-lsp.exe`를 넣는다.

## 언어 서버

설계와 확인은 `docs/specs/2026-11-12-lsp-design.md` 21절에 있다.

- 타입 정의로 가기(`textDocument/typeDefinition`): 지역 변수 · 매개변수 · 필드 · 식의 타입 선언으로 간다. `&T` · `^T` ·
  `?T` · `!T`는 안쪽 타입으로 간다. 파일이 없는 타입(`int`, 표준 모듈의 타입)은 답이 없다.
- 구현으로 가기(`textDocument/implementation`): trait 이름에서는 `with`로 그 trait를 선언한 타입들로, trait 메서드(선언
  또는 trait를 거친 호출)에서는 그것을 구현한 메서드들로 간다. 문서와 문서가 쓰는 모듈의 타입만 안다.
- 선택 넓히기(`textDocument/selectionRange`): 단어, 문자열, 괄호 쌍, 줄, 문장과 그 블록, 바깥 블록, 문서 순서로 넓힌다.
  텍스트만 보므로 컴파일되지 않는 문서에서도 된다.
- 모듈 경로 링크(`textDocument/documentLink`): `use lib './lib.cy'`와 `use { a, b } from './lib.cy'`의 경로와 URL을 연다.
  중괄호 목록이 여러 줄이어도 된다. 표준 모듈 이름(`'math'`)은 파일이 없어 링크가 아니다.
- `use { a, b } from 'mod'`의 중괄호 안 완성: 그 모듈이 선언한 이름 가운데 아직 적지 않은 것을 낸다. `from 'mod'`를 쓰기
  전에는 목록이 비어 있다(전에는 scope의 이름을 모두 냈다). 항목의 hover · 정의로 가기 · 참조 · 이름 바꾸기는 그 모듈의
  선언을 가리킨다.
- `?.` 뒤의 완성: `opt?.`에서 payload의 멤버를 낸다(`p?.next?.`, 다음 줄에서 잇는 `?.`, `&?T` 매개변수도). 전에는 목록이
  비어 있었다.
- 없는 이름을 가리키는 `use`(`use q = os.nope`, `use { a, b } from 'mod'`의 항목)가 있어도 본문을 검사한다. 전에는 그런
  문장 하나가 문서의 다른 오류와 멤버 완성 · 본문 안의 hover를 모두 막았다. `cyber check`와 `cl_vm_set_error_recovery`도
  같다: 그 `use`의 오류와 본문의 오류를 함께 낸다. 그 별칭을 쓰는 문장은 따로 보고하지 않는다.
- 함수 · 메서드의 시그니처나 `const`가 해석에 실패해도 본문을 검사한다. 전에는 선언 오류가 하나라도 있으면 본문의 오류,
  멤버 완성, 본문 안의 hover가 모두 없었다. 실패한 함수와 상수는 본문 검사 전에 모듈에서 빠지고, 그 이름을 쓰는 문장은
  따로 보고하지 않는다(선언을 고치면 그 문장의 오류가 보인다). 타입 · 타입 별칭 · 전역 변수 · `@`로 시작하는 hook이
  실패하면 전처럼 본문을 검사하지 않는다. `cyber check`와 `cl_vm_set_error_recovery`도 같다.
- 상수가 부른 함수 템플릿 인스턴스의 시그니처가 실패하면(`fn mk[X Any](a X) -> X.Nope`, `const K = mk[int](1)`) 그 오류만
  낸다. 전에는 'error.Unexpected' 진단이 하나 더 나왔다. `cyber check`도 같다.
- 범위 semantic tokens(`textDocument/semanticTokens/range`): 편집기가 보이는 부분부터 색을 입힌다.
- 증분 동기화: `didChange`가 바뀐 범위만 보낸다(`textDocumentSync.change` 2). 전체 텍스트를 보내는 클라이언트도 그대로
  된다.
- 요청 취소: 이미 도착한 `$/cancelRequest`가 가리키는 요청은 일을 하지 않고 `RequestCancelled`(-32800)로 답한다.
- 편집기 밖에서 바뀐 파일: 클라이언트가 동적 등록을 지원하면 `**/*.cy`의 `workspace/didChangeWatchedFiles`를 등록한다.
  `git checkout`이나 다른 프로그램이 바꾼 모듈이 다음 검사에 바로 반영된다.
- Windows: 입력이 멈출 때까지 검사를 미루는 150 ms 대기가 Windows에서도 동작한다. 전에는 키 입력마다 바로 검사했다.
- 포맷: `\r\n` 문서는 줄 끝을 유지한다. 전에는 바뀐 것이 없어도 문서 전체를 `\n`으로 바꾸는 편집을 보냈다.
- 서버가 만드는 파일 URI는 드라이브의 `:`를 그대로 쓴다(`file:///C:/dir/a.cy`, 전에는 `C%3A`).
- C API: `cl_vm_type_def_at`, `cl_vm_implementations_at`, `CLLocation`을 더한다.
- VS Code 확장 0.2.0: `cyber-lsp`를 PATH와 설치 폴더(`Program Files\cyberscript`, `/usr/local/bin`, Homebrew)에서 찾는다.
  명령 "Cyber: Run File"(편집기 제목의 실행 버튼)과 "Cyber: Show Language Server Output", 설정 `cyber.path` ·
  `cyber.trace.server`, 서버 버전을 보이는 언어 상태 항목, `:`로 끝난 줄 다음의 자동 들여쓰기를 더한다.

## 언어

- 함수 · 람다 · 클로저가 `?Func[F]`에도 들어간다. `Func[F]`로 바꾼 뒤 옵션으로 감싼다(`on_value ?Func[fn(int) -> int] = none`
  필드에 `twice`). 전에는 'Expected type `?Func[...]`, found `fn(...)`'였다.
- `use { cos, pi } from 'math'`로 모듈의 이름을 바로 가져온다. 함수는 오버로드 전체가 오고 상수 · 전역 · 타입 · 템플릿도
  된다. 그 모듈이 선언한 이름만 가져온다. `from`은 이 자리에서만 키워드다. 서로 가져오는 모듈도 된다.
- `use` 문의 잘못된 첫 토큰 문구가 'Expected a name, `{` or `*` after `use`.'로 바뀌었다. `from ... import` 안내 문구도
  새 문법을 알려 준다.

- 깨지는 변경: 반환값이 없는 함수의 결과로 이름을 선언하면 컴파일 오류다(N-295). `k := log(1)`과 `const K = log(1)`은 'The
  expression has no value, so `k` cannot be declared with it. Write the expression as a statement of its own.'다. 전에는
  `void`가 담겼다. 고치는 방법: 호출만 문장으로 쓴다. 타입을 적은 `var k void = log(1)`, `_ = log(1)`, 지역 변수의 `k := _`은 된다.
  템플릿 안에서 결과 타입이 타입 인자 때문에 `void`인 `y := f(x)`도 된다.
- 상수에 함수를 담을 수 있다(N-294): `const K = h`, `const K = id[int]`, `const K = P.new`, `const K fn(int) -> int = h`.
  `K(1)`은 `h(1)`과 같고 컴파일 시간에도 부를 수 있다. 상수 구조체의 필드나 배열의 원소로는 아직 안 된다.
- 이름 붙인 인자를 계획에서 뺐다. `f(3, b: 1)`, 컴파일 시간의 `const K = f(3, b: 1)`, `spawn f(3, b: 1)`, Python 꼴 `f(3, b=1)`이 모두 'Cyber
  has no named arguments. Pass `b` by position. A function with optional settings takes a struct with default field
  values, and the call passes `{b: ...}`.'다. 전에는 'A call cannot have named arguments.', 'This compile-time expression is
  not supported: `namedArg`.', 'A `spawn` call cannot have named arguments.', 'Expected `)`.'였다. 매뉴얼 "Named parameters"
  절이 옵션 struct 관용구를 보여 준다(`docs/decisions/project_planned_features.md`).

## 동시성

- `scope` 블록의 fiber는 리스트 원소나 참조 뒤 자리를 빌리지 못한다(`s.start(kept, {&ys[1]})`, N-374). 리스트의 복사본
  (`ys := xs`)이 원소를 같이 쓰므로, 다른 fiber(`s.start(free, {&&xs[1]})`)나 본문이 그 원소를 풀 수 있었고, fiber가 도는
  동안은 아무 검사도 없어 해제된 메모리를 읽었다. 이제 'A fiber of the `scope` block cannot take `ys[1]`: it borrows into
  the elements of a list or behind a reference, ...' 컴파일 오류다(깨지는 변경). 리스트와 색인을 넘긴다(`{&rows, 1}`).
  표시를 쥔 지역의 빌림(`r := &ys[1]`, `{r}`)도 같은 이유로 거부한다.
- `Array[T]`와 `Heap[T]`를 `spawn`의 인자 · 결과로 보낸다. 원소를 받는 스레드의 힙에 복사하고, `Heap`은 순서를 그대로
  둔다. 둘 다 `NoCopy`라 인자는 `move`로 넘긴다.
- 보낼 수 없는 원소를 담은 `Array` · `Heap` · `Map`(`Array[^Node]`, `Map[str, ^Node]`)은 `spawn`에서 바로 'Expected
  sendable' 컴파일 오류다. 전에는 결과를 `await`할 때만 오류가 났고, await하지 않으면 컴파일됐다.
- `[]T`와 `Array[T]`의 원소 타입에 `@send`가 있으면 참조가 없어도 그 `@send`로 보낸다. 전에는 슬라이스가 바이트로
  복사해 `@send`를 건너뛰었다.
- 'Expected sendable' 문구가 받는 타입에 `Array`와 `Map`을 더해 적는다.
- 박스 `^T`를 `spawn`의 인자 · 결과로 보낸다. 받는 스레드의 힙에 새 객체로 복사하고, 두 스레드는 객체를 공유하지
  않는다. `spawn` 한 번의 인자 전체, 또는 결과 하나 안에서는 같은 객체를 가리키던 박스가 받는 쪽에서도 한 객체를
  가리킨다. 박스의 고리도 고리 그대로 복사되고 끝난다. 클로저, `@size` 타입과 `^void`의 박스, `RefChild`는 보내지
  않는다.
- 사용자 `@send`에서 `dst.send(&self.field)`로 아무 보낼 수 있는 값이나 보낸다. 박스 필드는 이렇게 보낸다. 저장해 둔
  `Thread`로 전송 밖에서 부르면 '`Thread.send` is called outside of a `@send` that `spawn` runs.' panic이다.
- 인자를 보내는 `@send`가 만든 복사본을 버려도(`_ = dst.send(&self.a)`, `_ = self.s.@send(dst)`) 새 스레드의 힙에서
  해제한다. 전에는 보내는 스레드가 남의 힙 객체를 제 힙에 해제해, Debug는 abort하고 릴리스 빌드는 힙을 망가뜨렸다(N-300).
- 인자를 보내는 사용자 `@send`가 복사본을 반환하는 값 밖에 두거나(global, 원본 박스의 payload), 반환하는 값에 보내는
  스레드의 값을 넣으면(`self.s + '!'`, 원본 박스, `c += x`로 고친 복사본) `spawn`이 panic한다(N-301). 새 스레드는
  시작하지 않는다. 인자가 사용자 `@send`에 닿지 않는 `spawn`은 검사하지 않아 비용이 없다.
- 참조를 담은 벡터 `[N]T`와 부분 벡터 `[..N]T`를 `spawn`의 인자 · 결과로 보낸다(`[3]str`, `[2]^Node`, `[..4]Found`).
  원소마다 `@send`를 부르고, 부분 벡터는 길이까지만 보낸다. 원소를 보낼 수 없으면 전처럼 'Expected sendable' 컴파일
  오류이고, 그 문구의 목록에 vectors가 더해졌다. 크기 0인 `[0]str`을 인자로 넘기면 'Internal error: the code generator
  does not cover `bitcast` of `Vector`'로 멈추던 것도 고쳤다.
- 결과를 보내는 사용자 `@send`가 끝난 스레드의 값을 쥐거나(반환값의 `R{s: self.s}`, global) 바꾸면(`self.b.s = ...`)
  `await`가 'A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, and
  change only the copy.' panic이다(N-303). 전에는 Debug에서 VM이 'Retaining untracked heap object'로 죽고 릴리스 빌드는
  해제될 힙의 값을 쥐거나 힙을 망가뜨렸다. 결과의 `@send`가 받는 스레드에 새로 만든 값은 그대로 된다. 검사는 결과
  타입이 사용자 `@send` · trait 객체 · 클로저에 닿을 때만 돌고, 원본을 복사 전후로 한 번씩 훑는다. 위반한 스레드는
  프로그램 끝까지 남는다.
- 트레이트 객체 `^Dyn[T]`를 `spawn`의 인자 · 결과로 보낸다(`Array[^Dyn[Handler]]`도). 객체는 그 구체 타입의 박스로
  복사하고, 같은 객체를 `^S`와 `^Dyn[T]`로 함께 보내면 받는 쪽에서도 한 객체다. 구체 타입은 런타임에만 알 수 있어, 보낼
  수 없는 타입이면 `spawn`이 'Expected sendable: `S`. A trait object `^Dyn[...]` or a closure holds it, so `spawn`
  finds out only at runtime that it cannot send it.' panic이다. `spawn`하지 않는 프로그램은 시작 비용이 그대로다.
- 클로저 `Func[...]`를 `spawn`의 인자 · 결과로 보낸다(`Array[Func[...]]`, 레코드의 콜백 필드도). 같은 코드를 도는 새
  함수 객체에 캡처의 복사본을 담는다. 바깥과 공유하던 `^T` 캡처는 받는 스레드에서 새 박스라 한쪽의 변경을 다른 쪽이
  보지 못한다. 보낼 수 없는 캡처(함수 값의 박스 `^Func[...]` 등)는 위와 같은 panic이고, borrow를 담을 수 있는 `OpaqueFunc`는
  보내지 않는다. 클로저를 `spawn`의 진입으로 쓰는 것은 여전히 컴파일 오류다.
- `http_server.serve_parallel`이 `serve`처럼 클로저 핸들러를 받는다. 요청마다 스레드가 캡처의 복사본을 받아, 경로 표 같은
  설정을 `^Map`에 담아 캡처하면 된다. 전에는 캡처 없는 함수만 받아 표를 핸들러 안에서 매번 만들어야 했다. 핸들러 타입
  `ParallelHandler`는 없어지고 둘 다 `Handler`다(깨지는 변경: 그 이름을 쓴 코드는 `Handler`로 바꾼다). 캡처의 변경은
  그 요청의 스레드에만 남아, 캡처한 카운터는 쌓이지 않는다. 보낼 수 없는 캡처(`^FutureResolver` 등)는 첫 요청이 아니라
  `serve_parallel`을 부를 때 'Expected sendable' panic이다.
- 'Expected sendable' 문구가 박스를 받는 타입에 더한다.
- 넷 이상의 타입이 서로를 담는 고리(`Expr` · `Stmt` · `Block` · `Decl` 같은 구문 트리)도 `spawn`으로 보낸다. 전에는
  'The calls at compile time are nested too deeply.' 컴파일 오류였다.

## 표준 모듈

- 새 `log` 모듈: 단계별 · 구조화 로그. `log.info('served', 'path', p, 'ms', 12)`처럼 메시지 뒤에 키-값 짝을 6개까지
  받는다(짝이 홀수면 컴파일 오류). 단계는 `debug` · `info` · `warn` · `error`, 기본 `info`. `log.setup`으로 형식(사람용
  text, JSON Lines), 시각, 출력(stderr · stdout · 파일 이어 쓰기)을 정한다. `log.with`는 필드를 단 `Logger`를 준다. 설정은
  프로세스 전체에 걸리고 한 줄은 통째로 나간다. text 형식은 제어 문자를 이스케이프해 로그 주입을 막는다. `use log`는 그
  파일에서 core `log(x)`를 가린다.
- CLI: stderr에 쓰지 못하면(닫힌 stderr, 꽉 찬 파이프) `eprint`가 panic하던 것을 고쳤다. 글은 버려진다.
- `term.raw()` · `Raw.read()` · `term.read_key()`: 키를 하나씩 읽는다(`Key`, `key.name()`이 `'ctrl+c'` · `'up'` 꼴).
  끝 · `os.exit` · panic · Ctrl-C 뒤 터미널을 되돌리고, Ctrl-Z는 되돌린 채 멈췄다가 다시 raw로. 그 위에
  `term.select(prompt, items)` 화살표 메뉴와 `term.confirm(prompt)`, 바이트를 읽는 `term.parse_keys`.

- `xml.decode(T, src)` · `xml.to(T, &el)`: 요소를 struct로 푼다. 필드 이름이 속성이나 자식 요소에 맞고, `_text`는 요소의
  text, 슬라이스는 반복 요소. 오류는 `Type` · `MissingField` · `Overflow`, `Diag.path`가 자리를 가리킨다.

- `crypto.password_key(pw, salt[, opts])`: 비밀번호로 `seal` 키(32바이트, argon2id)를 만든다. `crypto.needs_rehash(stored,
  opts)!`: 저장된 해시의 알고리즘 · 비용이 `opts`와 다르면 true.

- `http_server`가 멈출 때 열린 WebSocket을 1001(Going Away)로 닫는다. 기다리던 `recv`는 클라이언트의 답을 받고
  `none`, 그 뒤 `send`는 `error.Closed`(로그 없이 handler 끝). 깨지는 변경: `Response.takeover` 함수가 셋째 인자
  `http_server.Takeover`(`stopping()`, 멈출 때 따로 fiber에서 부르는 `on_stop(fn)`)를 받는다.

- 새 모듈 `xml`(순수 Cyber): `parse` → `Element`(`name` · `attrs` · `children` · `ns`), `find` · `find_all`(`*` ·
  `//` · `{uri}local` · `[@a]` · `[@a='v']` · `[n]`), `text` · `all_text` · `attr`, 이벤트 `reader`, `encode`(`indent` ·
  `declaration`). 선언이 있는 DTD는 `error.Dtd`, 엔티티는 미리 정의된 다섯과 문자 참조만(엔티티 폭탄 · XXE 없음).
- 새 모듈 `archive`: tar · tar.gz · zip 쓰기와 읽기, tar.zst · tar.xz 읽기. `create` · `extract` · `list` ·
  `open`(항목 반복, `read` · `read_part`) · `writer`(`add_path` · `add_bytes` · `add_dir` · `finish`). `extract`는 절대
  경로 · `..` · 링크 경유 · 바깥 링크를 `error.UnsafePath`로 거절하고, 크기 4 GiB · 항목 100000개 한도(`error.TooBig`).
- `os.Cmd.start_pty(opts)` → `os.Pty`: 의사 터미널로 프로그램을 띄운다(macOS · Linux). `read` · `read(timeout)` ·
  `read_all` · `write` · `resize` · `wait` · `wait_code` · `kill` · `pid`. `TERM=xterm-256color`, 값이 사라지면
  hangup 뒤 프로세스 그룹에 `SIGKILL`. Windows는 ConPTY(1809 이상, 배치 파일은 `error.InvalidArgument`).

- `sqlite.Options.wal`: 열 때 `journal_mode = WAL`과 `synchronous = NORMAL`. WAL이 안 되는 DB(메모리)는 `error.Server`.
  매뉴얼 SQLite 절에 Litestream 운영 예(systemd, `replicate -exec`, `restore`)를 더했다.

- `http_server`: 스트리밍 응답 `Response.stream`(chunked, 연결의 fiber에서 도는 함수가 `Stream.write`), SSE
  `http_server.events(fn)`과 `Stream.event` · `comment` · `stopping`, 101 뒤에 연결을 넘기는 `Response.takeover`.
- `websocket.upgrade(req, handler[, UpgradeOptions])`: `http_server` 요청을 WebSocket으로 받는 서버 쪽. 서브프로토콜
  선택, 마스킹 없는 프레임 거부(1002), handler가 끝나면 1000 · 실패하면 1011.
- `websocket`: `recv`의 자동 pong도 `recv`의 대기(없으면 2초) 안에서 쓴다. 읽지 않는 상대가 `recv`를 붙들 수 없다.
- `net.Conn.take()`: 소켓을 새 `Conn`으로 옮기고 원래 것은 닫힌 상태로 둔다.

- 새 모듈 `websocket`: `ws://` · `wss://` 클라이언트. `connect`, `send`(텍스트 · 바이너리), 닫히면 `none`을 주는
  `recv`(자동 pong, 조각 재조립, 크기 상한 `max_message`), `ping`, `close(code, reason)`, `set_timeout`, 핸드셰이크 실패
  이유 `Diag`.
- 새 모듈 `dns`: `mx` · `txt` · `srv` · `cname` · `ns` · `a` · `aaaa` · `reverse`와 모든 레코드를 `dig` 꼴로 주는
  `query`. 서버는 `/etc/resolv.conf`(Windows는 동작 중인 어댑터의 IPv4 · IPv6 서버, 메트릭 순)나 `Options.servers`에서
  얻고, UDP 응답이 잘리면 TCP로 다시 묻는다. 없는 이름은 `error.HostNotFound`, 레코드가 없으면 빈 리스트.
- 새 모듈 `crypto`: `seal` · `open`(XChaCha20-Poly1305, 무작위 nonce, 바뀐 값은 `error.Auth`), nonce를 직접 주는
  `encrypt` · `decrypt`(ChaCha20-Poly1305 · AES-256-GCM도), Ed25519 · ECDSA P-256 서명(`generate`, `key_pair`, `sign`,
  `verify`), `password_hash` · `password_verify`(기본 argon2id PHC 문자열, bcrypt · scrypt, 다른 시스템의 `$2a$` · `$2y$`
  · `$argon2i$`도 읽음, 비용 한도를 넘는 저장 문자열은 `error.Format`), `hkdf`. `hash`는 그대로이고 비밀번호 저장은
  `crypto.password_hash`를 권한다.
- 새 모듈 `cron`: 5필드 cron 식과 별칭(`@daily` 등) 파싱, `Schedule.next(after)`(시간대의 DST는 Vixie cron 규칙),
  `matches`, 프로세스 안 대기 `wait(zone)`.
- 테스트 러너: `test.run({test.it('name', fn), ...})`가 케이스마다 스레드를 따로 써서 panic을 그 케이스에 가두고,
  실패한 줄과 센 수를 찍고, 실패가 있으면 끝에 panic한다. `skip`, `only`(쓰면 실행이 실패), `on_main`(global을 쓰는
  케이스), `bench`(`-bench`에서만, 중앙값)가 있다. 여러 줄이 되는 값(구조체, 리스트, 줄바꿈 있는 텍스트)의 `eq` 실패는
  다른 줄만 unified 모양으로 보인다. `case`가 예약어라 이름은 `it`이다. 새 서브커맨드 `cyber test [경로...] [-filter
  text] [-bench]`는 `*_test.cy`를 찾아 파일마다 프로세스를 따로 띄우고 센 수를 모은다. 깨지는 변경: 확장자 없는
  `test`라는 스크립트는 `cyber ./test`로 돌린다. `test` 모듈의 panic trace 줄 번호가 바뀌었다.
- `Future.panic_trace()`: panic한 스레드의 스택 프레임을 panic 보고와 같은 모양의 텍스트로 준다.
- 새 모듈 `diff`: Myers 최단 편집(`lines`, `items`), unified 패치 만들기 · 읽기 · 적용(`unified`, `parse`, `apply`).
- `http_server`에 쿠키와 CSRF를 더했다: `req.cookie(name)` · `req.cookies()`, `Cookie`(`http_only`, `same_site: .lax`가
  기본) · `res.set_cookie(c)`(쿠키마다 `Set-Cookie` 한 줄), `csrf_token(secret, session)` · `csrf_verify`. 깨지는 변경:
  `headers`의 `Set-Cookie`는 이제 핸들러 오류(500)다. `cookies`를 쓴다.
- `os`에 시스템 정보를 더했다: `uptime`, `memory`(`total`, `available`), `process_memory`(RSS), `disk_usage(path)`
  (`total`, `free`, `available`), `load_avg`(Windows는 `none`), `user`(`name`, `uid`, `gid`).
- 새 모듈 `mime`: `mime.from_path(path)` · `mime.from_ext(ext)`가 확장자로 `Content-Type`을 준다(텍스트는
  `charset=utf-8`, 모르면 `application/octet-stream`, 약 90개).
  `encoding.escape_html(s)`: `& < > " '`를 엔티티로 바꾼다.
- `time.every(d)`: 곧바로, 그다음 `d`마다 틱을 내는 생성기다. 값은 시작부터 센 틱 번호이고, 본문이 늦어 놓친 틱은
  버린다(Go `time.Ticker`와 같다). fiber 안에서는 그 fiber만 기다린다. `d`가 0 이하면 panic이다.
- `term`: `wrap(s, width)` · `slice(s, start, end)` · `truncate(s, width)`가 표시 너비로 텍스트를 맞추고 스타일을
  유지한다(줄이 바뀌면 다시 연다). `table(rows, {align, header, border})`는 열을 맞춘 텍스트를 돌려준다.
  `progress(total, label)`는 stderr가 터미널일 때만 진행 표시줄을 그린다. 커서 · 지우기 escape(`clear_line`,
  `cursor_up` 등)와 `interactive(stream)`을 더했다. `display_width`는 같은 글자 단위로 다시 세어 `☝️🏻`(VS16 뒤 피부색)가
  2이고, `strip`은 잘못된 UTF-8 바이트가 있어도 escape를 지운다.
- 새 모듈 `semver`: SemVer 2.0.0 버전을 읽고(`semver.parse`) 연산자 · `order`로 비교한다(build 메타데이터는 빼고). npm
  범위(`^` `~` `1.x` `1.2 - 2` `||`)를 `satisfies` · `parse_range` · `max_satisfying`으로 검사한다. 프리릴리스는
  범위가 같은 세 숫자의 프리릴리스를 적을 때만 든다.
- `json`: `ParseOptions` · `DecodeOptions`의 `comments`(`//` · `/* */`)와 `trailing_commas`로 JSONC 설정 파일을 읽는다.
  옵션 없이 만나면 메시지가 옵션 이름을 알려 준다. `json.parse_lines(src)` · `json.decode_lines(T, src)`는 JSON Lines
  (NDJSON)를 읽고, `diag.line`이 파일의 줄이다. 줄 단위 메시지는 'the end of the line'이다. `parse`도 맨 앞 UTF-8 BOM을 건너뛴다(전에는
  'found byte 0xef'). `\`로 끝나는 문자열의 메시지가 NUL 문자를 찍던 것을 고쳤다.
- `random.uuid7()` · `random.uuid5(namespace, name)`와 이름공간 상수 `random.ns_dns` · `ns_url` · `ns_oid` · `ns_x500`
  (RFC 9562, Python `uuid`, Bun `randomUUIDv7` · `randomUUIDv5`). `uuid7`은 밀리초 타임스탬프 뒤에 42비트 카운터를 두어
  한 프로세스 안에서는 스레드가 달라도 늘 커진다(Python 3.14와 같은 꼴). `uuid5`는 namespace가 먼저이고(Bun과 반대),
  잘못된 namespace는 panic이다.
- `os.load_env_file(path)` · `os.parse_env(text)`: `.env` 파일을 읽는다(Node `process.loadEnvFile` · `util.parseEnv`,
  python-dotenv). 이미 있는 변수는 덮지 않고, `{override: true}`면 덮는다. `export ` 접두, `#` 주석, 작은따옴표 ·
  backtick(그대로) · 큰따옴표(`\n` 등 이스케이프, 여러 줄)를 읽는다. `${VAR}`는 치환하지 않는다. 그 밖의 꼴은
  'error.Syntax'이고 아무것도 설정하지 않는다. `os.EnvDiag`가 줄 번호와 메시지를 준다. CLI가 `.env`를 저절로 읽지는 않는다.
- `os.which(name) -> ?str`: `os.cmd`가 돌릴 프로그램의 경로를 돌려준다(셸 `which`, Bun `Bun.which`, Python
  `shutil.which`). 없으면 `none`. `PATH`의 빈 항목은 건너뛰고, 현재 디렉터리는 `PATH`가 `.`로 가리킬 때만 본다(Windows도).
  Windows는 `PATHEXT`에서 돌릴 수 있는 확장자(`.com` · `.exe` · `.bat` · `.cmd`)를 그 순서로, Go처럼 소문자로 붙여 본다
  (`which('cmd')`와 `which('cmd.exe')`가 같은 경로).
- `os.cmd`는 프로그램을 시작하는 때의 `PATH`에서 찾는다. 전에는 POSIX에서 프로세스가 시작할 때의 `PATH`를 써서
  `os.set_env('PATH', ...)`가 먹지 않았다('error.NotFound'). Windows에서는 현재 디렉터리를 먼저 보지 않는다(깨지는 변경,
  Go 1.19와 같은 보안 변경). 파이프라인의 프로그램은 어느 것도 시작하기 전에 모두 찾는다. `PATH`의 파일이 실행 권한이
  없으면 'error.PermissionDenied'.

- 새 모듈 `sqlite`: SQLite 3.55를 amalgamation으로 내장한다(바이너리 약 1.4 MB 증가, wasm 빌드에는 없음). API는
  `postgres` · `mysql`과 같다: `sqlite.open(path)`(`':memory:'`, `file:` URI), `exec` · `query` · `query_one` ·
  `transaction` · `pool`, `last_insert_id()`, `in_transaction()`, `last_error()`. 자리표시는 `?`와 `$1`. 열은 제 타입에서만
  바뀌고(텍스트는 `int`가 아님), 잠금 대기가 `busy_timeout`(5초)을 넘으면 `error.Busy`. `foreign_keys`는 기본으로 켠다.

- 새 모듈 `redis`: Redis와 같은 프로토콜의 서버(Valkey, KeyDB, Dragonfly)의 클라이언트다. `net` 위의 Cyber 코드다
  (`docs/decisions/project_redis.md`).
  - `redis.connect(url, opts)`: `redis://user:pw@host:port/db`, `unix:///path?db=&password=`. `rediss://`는
    `error.Unsupported`, 비밀번호 없는 user는 `error.InvalidUrl`이다. 연결할 때 `HELLO 3`으로 RESP3를 쓰고, 비밀번호 ·
    권한이 아닌 오류(Redis 6 전의 'ERR unknown command', `NOPROTO`)면 RESP2로 내려가 `AUTH` · `CLIENT SETNAME`을 보낸다.
    `{protocol: 2}`는 RESP2만 쓴다.
  - 타입이 있는 함수: `get` · `get_bytes` · `set`(`SetOptions`의 `ttl` · `nx` · `xx` · `keep_ttl`) · `del` · `exists` ·
    `incr` · `expire` · `ttl` · `hget` · `hset` · `hdel` · `hgetall` · `lpush` · `rpush` · `lpop` · `rpop` · `lrange` ·
    `publish` · `keys`(`SCAN`) · `ping`. `blpop` · `brpop(keys, wait)`은 서버에서 `wait`까지 기다려 `?redis.Popped`
    (`key` · `value`)를 준다. `set(key, bytes, opts)`로 바이트 값에도 `ttl` 등을 준다. 서버의 오류 응답은 첫 낱말로 `error.WrongType` · `Auth` · `NoPermission` ·
    `NoScript` · `ReadOnly` · `Busy` · `Reply`가 되고, 문구는 `last_error()`에 있다.
  - `call(args, timeout)`: 명령 하나의 응답 시간을 `Options.timeout` 대신 준다(`XREAD BLOCK` 등, `none`은 끝없이).
    `blpop` · `brpop`은 `Options.timeout`에 `wait`를 더해 기다린다.
  - `call(args)`(`[]str` 또는 `[][]byte`), `pipeline(cmds)`, `transaction(cmds)`는 `redis.Value`를 돌려준다. RESP3의
    형식(`double` · `bool` · `big` · `map` · `set` · `push`, verbatim은 `bulk`로, attribute는 건너뜀)을 모두 읽는다.
    서버 오류는 `Value.error`다. `call`은 채널 명령 · `HELLO` · `RESET` · `MONITOR` · `SYNC` · `PSYNC` · `CLIENT REPLY` ·
    `QUIT` · `CLIENT TRACKING` · `CLIENT CACHING`을 `error.InvalidArgument`로 거절한다. `transaction`은 `MULTI`를 먼저 혼자 보내고(실패하면 명령을 보내지 않음),
    `WATCH`가 막으면 `error.Aborted`다. `ttl` · `expire`는 1 ms 아래를 올리고, 양수가 아닌 시간은
    `error.InvalidArgument`다.
  - `subscribe` · `psubscribe` · `unsubscribe` · `punsubscribe`와 `next_message()` · `next_message(timeout)`. RESP3에서는
    구독 중에도 다른 명령을 쓸 수 있고, RESP2에서는 `error.Subscribed`다. `next_message()`는 `timeout`과 무관하게
    기다린다. 읽지 않은 메시지는 10000개(`MaxPushes`)까지 두고 넘치면 오래된 것을 버린다.
  - 연결이 끊기거나 응답이 늦으면 그 명령이 실패하고, 다음 명령이 다시 연결한다(로그인 · `SELECT` · 구독까지).
    실패한 명령은 다시 보내지 않는다. `WATCH` · `call`의 `MULTI`가 남았거나 `SELECT` · `AUTH` · `CLIENT SETNAME`을
    보낸 뒤 끊기면 다시 연결하지 않고 `reconnect()`까지 `error.Closed`다(새 연결이 그것을 조용히 잃으므로). 1초 넘게 쉰
    연결은 명령 전에 서버가 닫았는지 보고(`net.Conn.try_read`) 먼저 다시 연결한다. `{reconnect: false}`면 전처럼
    `reconnect()`까지 `error.Closed`다. `Options.timeout`은 응답 하나 전체에 걸린다. 512 MiB(`MaxBulk`)를 넘는 길이와 64단(`MaxDepth`)보다 깊은 응답은
    `error.BadReply`다.
  - 연결 풀 `redis.pool(url, opts)`와 `pool.get()`: 한 스레드의 fiber들(`http_server.serve`의 핸들러)이 연결을 빌려
    쓴다. 빌린 `Client`는 스코프를 벗어나면 돌아간다. `size`(10)를 다 빌려 주면 fiber는 `wait`(5초)까지 기다리고 그
    뒤 `error.Exhausted`, fiber 밖에서는 바로 실패한다. 기다리는 fiber는 온 차례대로, 연결이 돌아오는 즉시 받는다. `SELECT` · `AUTH` ·
    `CLIENT SETNAME`(트랜잭션 안 포함) · 열린 `MULTI` · `WATCH` · 구독이 남은 연결, 응답을 기다리다 취소된 fiber의
    연결은 돌려주지 않고 닫는다. `idle_timeout`(5분)을 넘긴 연결은 닫는다. `pool.stats()`, `pool.close()`.
    다른 스레드로 보낸 풀(`serve_parallel`, `spawn`)은 같은 옵션의 빈 풀이 된다.
- `net.Conn.try_read(buf)`: 기다리지 않고 읽는다. 아무것도 오지 않았으면 `none`, 끝이면 0이다.
- `net.Conn.peer()`: 상대의 주소(`net.HostPort`). Unix 소켓은 `''`과 0이다.
- `http_server.Request.remote`: 클라이언트의 주소(`req.remote.host`, `req.remote.port`). nginx 뒤에서는 nginx의 주소라,
  nginx가 넣는 `X-Real-IP`를 nginx에서 온 요청에서만 믿는다. 매뉴얼 "HTTP server" 절에 nginx `upstream`과 포트마다
  프로세스를 띄우는 systemd 템플릿을 더했다.
- 예제 `examples/api_cache.cy`: 느린 JSON API 앞에 Redis 캐시와 클라이언트별 레이트 리밋을 두는 게이트웨이. Redis가
  내려가면 둘 없이 계속 답한다. 인자 없이는 가짜 upstream으로 시연한다(Redis 서버 필요).
- 새 모듈 `postgres`: libpq 없이 wire 프로토콜로 PostgreSQL에 붙는 클라이언트(`docs/specs/2026-12-31-sql-clients-plan.md`
  1단계). `connect(url)`, `exec`, `query(T, sql, args)`로 행을 struct · 한 열 타입 · `Row`로 읽는다. 인자는 `pg.Param`으로
  문장과 따로 보낸다(extended protocol). SCRAM-SHA-256 · MD5 · 평문 비밀번호 로그인, Unix 소켓.
- `postgres` 2단계: `transaction(f)`(오류면 rollback, 안쪽은 savepoint, 실패한 문장 뒤는 `25P02`), fiber가 나눠 쓰는
  `pool`, `Config.statement_timeout` · `read_timeout`, `cancel_key()`와 `pg.cancel`. 문장이나 트랜잭션 도중 취소된 fiber가
  남긴 연결은 다음 호출에서 `error.Closed`다.
  - 풀은 `redis` 풀과 같은 꼴이다. `pool.get()`이 `Conn`을 빌려 주고 스코프를 벗어나면 돌려받는다. `PoolOptions`의
    `size`(10) · `wait`(5초, 넘으면 `error.Exhausted`) · `idle_timeout`(5분) · `max_lifetime`, `pool.stats()`,
    `pool.close()`, 만들 때 한 번 연결한다. 기다리는 fiber는 온 차례대로, 연결이 돌아오는 즉시 받는다. 깨끗하지 않은
    연결(트랜잭션 중, 깨짐, 취소된 fiber가 남김)은 닫는다. 다른 스레드로 보낸 풀은 같은 옵션의 빈 풀이다.
- `postgres` TLS: `Config.ssl`(`disable` · `prefer` · `require` · `verify_ca` · `verify_full`)과 `ssl_root_cert`, URL의
  `sslmode` · `sslrootcert`. 기본은 libpq처럼 `prefer`라 TLS가 있는 서버에는 TLS로 붙는다. Unix 소켓은 TLS를 쓰지 않는다.
  인증서 실패는 `error.Certificate`, TLS 없는 서버에 `require`는 `error.Unsupported`. `pool`이 `max_lifetime`이 지난 idle
  연결을 빌려 주기 전에 닫는다. `prefer`는 핸드셰이크가 실패하면 libpq처럼 평문으로 다시 붙는다. `db.close()`는
  Terminate와 close_notify를 TLS로 보낸다. `cancel`은 연결이 TLS였으면 같은 검증으로 TLS를 거쳐 키를 보낸다(`prefer`는 이때
  TLS를 요구). 끝 0 바이트 없는 ParameterStatus는 panic이 아니라 `error.Protocol`이다.
- 새 모듈 `mysql`: libmysqlclient 없이 wire 프로토콜(protocol 41)로 MySQL 8 · 9와 MariaDB에 붙는 클라이언트
  (`docs/decisions/project_mysql.md`). `connect(url)`, `exec` · `query(T, ...)` · `query_one`은 `postgres`와 같은 꼴이고
  자리표시는 `?`다. 인자가 있으면 prepared statement(바이너리 행을 MySQL의 텍스트로 바꿈), 없으면 `COM_QUERY`.
  `caching_sha2_password`(서버 캐시가 없을 때의 전체 인증은 TLS나 Unix 소켓 위에서만)와 `mysql_native_password`,
  `ssl-mode`(`PREFERRED`가 기본) · `ssl-ca`, `last_insert_id()`, `ServerError.number`. `LOAD DATA LOCAL`은 거부한다.
  `transaction(f)`(savepoint, COMMIT 전에 끝난 트랜잭션은 `error.Server`), `pool`(`get`), `cancel`(`KILL QUERY`).
  인증서를 확인하지 않은 TLS로는 비밀번호 평문을 보내지 않는다(`allow-unverified-password=true`로 허용).
- `postgres` · `mysql`의 `pool.last_error()`: 마지막 문장이 실패한 `Conn`이 풀로 돌아오면 그 `ServerError`도 남긴다. 전에는
  연결 · 로그인 실패만 남아, `Conn`을 빌린 함수가 `error.Server`로 끝나면 핸들러가 까닭을 읽을 길이 없었다. 다음 `get`이
  지운다. `pool(cfg, opts, &&why)`는 첫 연결이 실패한 까닭을 준다(`connect(cfg, &&why)`와 같음).
- `csv.Options`에 `strict` · `ignore_unknown`(`decode` 전용). `strict`는 bool을 `true` · `false`로만, `str`이 아닌 칸의
  앞뒤 공백을 거부하고(`trim`이 먼저 지움), 헤더에 두 번 나온 열을 `error.Syntax`로 거부한다. `ignore_unknown: false`는
  필드가 없는 열을 새 오류 `error.UnknownField`로 거부한다. `csv.Error`에 이름이 하나 늘었다. 변환되지 않은 칸은 64바이트
  이하이고 제어 문자 · backtick이 없을 때만 `diag.msg`에 들어간다(그 밖은 'The cell is not a `int`.').
- `coap` `Request.cbor` · `Response.cbor`에 `(T, diag)` · `(T, opts)` · `(T, opts, diag)`: `cbor.DecodeOptions`를 받는다.
- `cbor.DecodeOptions{strict, ignore_unknown}`: `decode(T, data, opts)` · `to(T, v, opts)`. `strict`는 정수 자리의 float
  (`2.0`도)를 거부하고, `ignore_unknown: false`는 필드가 받지 않는 멤버를 새 오류 `error.UnknownField`로 거부한다(필드
  변환 전, 숫자 키도). `cbor.Error` · `cbor.ConvertError`에 이름이 하나 늘었다.
- `cbor` `diag.path`의 문자열 키는 JSON처럼 이스케이프되고 64바이트에서 `...`로 잘린다. 바이트 키는 `[h'0aff']`, 큰
  정수 · float 키는 그 수로 보인다(전에는 `[bytes]` · `[integer]` · `[float]`). `parse`가 `Diag.msg` · `pos`도 지운다.
- `toml.DecodeOptions{ignore_unknown}`: `decode(T, src, opts)` · `to(T, v, opts)`. 끄면 필드가 받지 않는 키가 새 오류
  `error.UnknownField`(`diag.path`는 첫 키, `diag.unknown`은 전부, 다른 변환이 끝난 뒤). TOML은 이미 타입이 엄격해
  `strict`는 없다. `toml.Error` · `toml.ConvertError`에 이름이 하나 늘었다.
- `json.DecodeOptions`: `decode(T, src, opts)` · `to(T, v, opts)`. `strict`는 `str` 필드의 숫자, 정수 필드의 `2.0` · `1e2`,
  `decode`에서 두 번 나오는 키(`error.Syntax`)를 거부한다. `ignore_unknown: false`는 필드가 아닌 멤버를 새 오류
  `error.UnknownField`로 거부한다(`json.Error` · `json.ConvertError`에 더해져, 이 집합을 빠짐없이 `switch`하던 코드는 case가
  하나 더 필요하다). `ParseOptions.unique_keys`. 기본은 지금처럼 느슨하다. `examples/tasks_api.cy`가 요청 본문에 쓴다.
- 새 모듈 `pool`: 연결 풀의 관리(연결 세기, 유휴 연결, 기다리는 fiber의 먼저 온 순서 대기열, `idle_timeout` ·
  `max_lifetime`, 닫기)를 제네릭 `pool.Core[T]`로 뺐다. `redis` · `postgres` · `mysql`의 풀은 이 위에서 돈다. 연결을 만들고
  깨끗한지 보는 일은 각 모듈이 한다(`docs/decisions/project_pool.md`). `redis.PoolOptions`에 `max_lifetime`을 더했다.
  `postgres` · `mysql`의 `PoolOptions` · `PoolStats`는 `pool.Options` · `pool.Stats`의 별칭이다. `stats()`에 `waiting`(기다리는
  fiber 수)이 붙는다.
- 예제 `examples/tasks_api.cy`: PostgreSQL 위의 JSON API(`/tasks` 목록 · 생성 · 조회 · 수정 · 삭제, `/health`). 요청마다
  `pg.Pool`에서 연결을 빌리고 오류는 모두 JSON(400 · 404 · 405 · 422, DB가 답하지 않으면 503, 로그에 SQLSTATE)이다.
  `DATABASE_URL`을 읽는다. 매뉴얼 "HTTP server"의 systemd 템플릿에 `EnvironmentFile`과 `SIGTERM` 설명을 더했다.
- 새 모듈 `tls`: 소켓 없이 바이트로 도는 TLS 1.3 · 1.2 클라이언트 세션(`tls.client(host, opts)`, `handshake` · `encrypt` ·
  `decrypt`). 검증은 `.full` · `.ca` · `.none`, 루트는 시스템 것 또는 PEM(`roots`). PEM 루트가 서명하지 않은 체인은 Windows에서도 시스템 신뢰로 넘어가지 않고 실패한다. `docs/decisions/project_tls.md`. 깨진 인증서는 panic이
  아니라 `error.Certificate`다(Zig의 TLS 클라이언트와 인증서 파서를 `src/std/zig_tls/`에 두고 DER 읽기에 경계 검사를 넣음).
  Windows의 정적 `libcyber`를 링크하는 C 호스트는 `ws2_32`와 함께 `crypt32`도 링크한다(시스템 루트와 시스템 신뢰).
  서버가 보낸 중간 인증서와 루트는 CA여야 한다(basicConstraints · keyUsage · pathLen · extKeyUsage, 버전 1 루트와 서버 인증서를 그대로
  루트로 준 경우는 예외). leaf의 extKeyUsage에 serverAuth가 없거나, 적용하지 않는 임계 확장이 있거나, 발급자에
  nameConstraints가 있으면(임계 여부와 상관없이) `error.Certificate`다. `.none`은 이런 검사를 하지 않는다. 서버가 정한 RSA 서명 길이, PSS 키 길이,
  이름 없는 alert도 panic이 아니라 오류다. SNI는 모든 검증 모드에서 보낸다(IP 주소 제외). `close()`는 close_notify, alert는 `last_error()`에 종류가 붙는다. 오류 뒤
  세션은 쓸 수 없고, 256 KiB 넘는 핸드셰이크, 64번 넘는 시도(레코드가 다 올 때마다 처음부터 다시 함), 빈 레코드는
  `error.Protocol`이다. 클라이언트 인증서를 요청하는 서버(MySQL)에는 빈 Certificate로 답한다(TLS 1.3 · 1.2).

- `hash.pbkdf2(alg, password, salt, rounds, length)`: PBKDF2(RFC 8018)로 키를 만든다. PostgreSQL의 SCRAM-SHA-256 로그인에
  쓴다(`docs/specs/2026-12-31-sql-clients-plan.md`). `.blake3`, 1 ~ 4294967295 밖의 횟수 · 길이는 panic이다.

## 수정

- Windows 콘솔에서 `os.input` · `os.read_line` · `os.read_password`가 친 한글을 콘솔 코드 페이지(한국어 Windows는
  CP949)의 바이트로 읽어 UTF-8이 아닌 문자열이 됐다. 이제 콘솔은 `ReadConsoleW`로 읽어 코드 페이지와 상관없이 UTF-8이다.
  이모지도 된다(`term.raw`의 이모지도 전에는 U+FFFD 키 둘이었다). Ctrl-Z와 Enter는 전처럼 입력 끝이다. 프롬프트의 Ctrl-C는
  프로그램을 끝내고, `os.Trap`이 있으면 치던 줄을 버리고 같은 프롬프트가 이어진다. 전에는 'error.Unexpected'였다.
- 빌림 지역에 자기 빌림에서 나온 값을 다시 대입하면(`r = idi(r)`, `s = s[0..1]`, `r = r`) 빌림 검사가 주인을 잃어 그 뒤의
  `xs = {}`를 받아들였고, 해제된 메모리를 읽었다(N-370). 이제 지역은 전에 빌린 것을 계속 빌려 'This needs exclusive access
  to `xs`, but another borrow of it is alive.' 오류가 난다.
- 안쪽 리스트를 가리키는 `scope` 결과를 지역에 담지 않고 그 리스트를 해제할 수 있는 배타 빌림과 같이 넘기면(`usr(first(o), p)`)
  해제된 메모리를 읽었다(N-370). 이제 호출 동안 결과가 가리키는 곳을 표시해 'Cannot change ... while a call or a loop up
  the stack borrows `first(o)` ...' panic이 난다.
- 지역 빌림 뒤의 평범한 리스트를 가리키는 빌림(`q := &o.*[1]` 뒤 `&q.*[0]`, `head(q)`, `h := &hs.*[0]` 뒤 `vf(h)`)을 그 리스트를
  풀 수 있는 `&&` 인자와 함께 넘기면 해제된 메모리를 읽었다(N-372). 이제 호출 동안 그 buffer를 표시해 'Cannot change ...
  while a call or a loop up the stack borrows ...' panic이다. 배타 빌림(`&&q.*[0]`), 벡터 원소(`&q.*[0][1]`), 옵션 · 벡터 안의
  리스트로 돌려주는 호출(`vf(h)`의 `&h.fs.?[0]`)은 그 리스트의 자리를 다른 인자와 비교해 'Cannot pass an exclusive borrow of
  ... together with a borrow of ...' panic이다. 지역 빌림 뒤 place를 trait 객체로 올린 지역(`var d &Dyn[Sh] = &q.*[0]`), 빌림
  벡터의 빌림을 거친 span(`w := &v` 뒤 `w[1].span()`), 지역 빌림이나 빌림 벡터 원소의 span 루프(`for q.span() |x|`,
  `for v[1].span() |x|`)도 표시한다. 바깥 호출의 앞 인자가 코드를 실행할 때(`eat2(first(o), usr2(first(o), p))`)도
  표시한다. 뒤 인자가 코드를 실행해 표시하면 순서가 바뀌는 호출(`usr5(first(o), p, g())`)은 '`first(o)` can point into a
  list that another argument of the call can free. ...' 오류다(깨지는 변경, 전에는 해제된 메모리를 읽었다).
  가지 식으로 고른 `scope` 결과(`usr(if (c) first(o) else second(o), p)`)도 호출 동안 표시한다.
  지역 빌림 뒤 리스트의 원소를 가지 식으로 고른 값(`if (c) &q.*[0] else &q.*[1]`, `q := &o.*[1]`)도 인자로 넘기거나
  지역에 담는 동안 그 리스트를 표시한다. 그런 가지 값을 담은 literal · choice case · 옵션과 그 필드 읽기(`(if (c) W{r: &q.*[0]}
  else ...).r`)도 같다.
  `scope` 함수가 안쪽 리스트로 돌려준 `&&` 빌림(`usrx(firstx(o), p)`)과, 그런 결과를 담은 가지 값의 필드도 호출 동안
  표시한다.
  빌려 준 값이 지역 자체의 빌림만 담은 literal이면(`b := B{v: {&x, &y}}`, 함수가 `b`를 바꾸지 않을 때) 거부하지 않는다.
  빌려 준 값의 벡터 · 옵션 · case 안 빌림 뒤 리스트로 돌려줄 수 있는 호출(`hq(&b)`, `b := B{v: {&o.*[0], &o.*[1]}}`)은 표시할
  수 없어, 그 리스트를 풀 수 있는 `&&` 인자와 함께면 '`hq(&b)` can point into a list behind a borrow that a vector, an option
  or a case holds in what it is lent, ...' 오류다.
- 매개변수나 그 빌림 필드를 본문에서 다시 묶은 뒤(`q = &o.*[1]`, `b.q = &o.*[1]`) `scope` 호출에 빌려 준 결과를 지역에 담으면, 빌림을 거친 해제 뒤 해제된 메모리를
  읽었다(N-371). 이제 다시 묶은 매개변수는 지역 빌림처럼 표시해 'Cannot change `the elements of a list` while a local
  borrows ...' panic이다.
- `return`이 지역 변수를 정리하는 동안 소멸자(`@deinit`)가 `suspend`하고 그 fiber를 cancel하면, 반환하던 값이 새었다
  (N-65). 이제 cancel이 그 값도 풀어 준다. 빌림을 담은 값(`scope` 결과, `V{r: x, s: ...}`)도 같다(N-373).
- 빌림을 잡은 클로저가 함수 포인터 지역 변수도 잡으면 그 사본의 상자가 새어 프로그램 끝에 'Memory leak: 1 heap object ...
  `funcptr_t` x1.' panic이 났다(N-83). 이제 클로저와 같이 풀린다.
- 벡터 리터럴에 다른 타입의 원소를 넣으면(`[2]V`에 `{W{x: 1}, W{x: 1}}`) 'Internal error: the code generator does not cover
  `init` in `main`.'이었다(N-209). 이제 'Expected type `V`, found `W`.' 오류다.
- 벡터 · 리스트 원소의 case payload 빌림을 지역에 담으면(`p := &arr[0].!s`) 참조를 말하는 잘못된 문구 '... borrows a place behind a
  reference that is read with a call or an index, ...'로 거부됐다(N-368). 이제 받아들이고, 그 원소를 바꾸면 빌림 검사 오류나
  panic이 난다.
- 빌림을 담은 벡터의 원소로 안쪽 리스트를 빌리거나(`v[1].span()`, `for v[1].* |x|`) 빌림을 가진 struct를 빌려 준 `scope` 함수의
  결과를 담으면(`qq(&b).span()`, `wf(WH{h: &hs.*[0]})`) 해제된 메모리를 읽었다(N-370). 이제 그 리스트를 표시해 panic한다.
- Windows에서 `os.cmd`가 종료 코드의 아래 8비트만 돌려줘서 `exit 256`이 0, 곧 성공이었다(`run`이 오류를 내지 않음).
  이제 `GetExitCodeProcess`의 코드 전체를 부호 없이 돌려준다. Ctrl-C로 끝난 프로그램은 58이 아니라 3221225786
  (`STATUS_CONTROL_C_EXIT`)이고, `exit -1`은 255가 아니라 4294967295다. `os.Pty.wait_code`와 같다.
- Windows에서 Ctrl-C를 무시하게 띄워진 프로세스(CI 러너, 일부 편집기나 데스크톱 앱 아래)가 연 `os.Pty`에 `'\x03'`을 써도 프로그램이
  멈추지 않았다. 자식은 이 무시 플래그를 물려받는다. 이제 띄우는 동안만 플래그를 꺼서 새 창에서처럼 Ctrl-C가 닿는다.
- Windows에서 `cyber fmt` · `cyber check` · `cyber test`가 `src/a`처럼 `/`로 준 디렉터리 아래에서 찾은 파일을
  `src/a\b.cy`처럼 섞인 구분자로 찍었다. 이제 준 경로가 쓴 구분자를 따라 `src/a/b.cy`로 찍는다. 구분자가 없는 `.`은
  시스템의 `\`를 쓴다.
- Windows에서 260자가 넘는 경로가 'error.NotFound'였다. 이제 `os`의 파일 함수, `os.disk_usage`, `os.watch`가 Go · Rust처럼
  긴 경로에 `\\?\` 접두어를 붙여 받는다. `cyber.exe`는 `longPathAware` 매니페스트를 달아 접두어를 받지 않는
  `os.chdir`도 Windows의 긴 경로 설정이 켜져 있으면 받는다. `os.cmd(...).dir(path)`는 260자 아래여야 한다. 255자를
  넘는 이름 하나는 'error.NotFound'가 아니라 'error.InvalidArgument'다. `docs/decisions/project_windows_long_path.md`.
- Windows의 REPL이 파이프로 받은 입력에도 프롬프트 `> `를 찍었다. 이제 POSIX(linenoise)처럼 터미널일 때만 찍는다.
- `if` · `switch` 식의 가지나 `?else`가 계산된 인덱스로 리스트 원소를 빌리고 지역 변수가 그것을 잡으면
  (`v := if (c) &ys[k + 1][0] else &ys[0][0]`) 표시가 빠져 해제된 메모리를 읽을 수 있었다(N-319). 이제 컴파일 오류다:
  '`&ys[k + 1][0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), ...'. 인덱스를 앞 문장에서 계산한다.
  `switch` 캡처를 인덱스로 쓰는 가지, `?.` 체인, 그런 가지를 품은 값, 그런 가지를 도는 `for`도 같다.
- 가지 식이 준 리스트를 다시 인덱싱한 자리(`v := &(if (c) &ys[0] else &ys[1])[0].ns[0]`)를 지역 변수가 잡으면 안쪽
  리스트가 표시되지 않아 해제된 메모리를 읽을 수 있었다(N-320). 이제 가지들의 리스트를 표시해 바꾸면 panic한다.
  가지 값이 리스트를 바로 빌리지 않거나(`r`, 호출 결과, `?else`) 가지 값에서 더 들어간 리스트(`(if ...).p[0]`,
  `(if ...)[0][0]`)면 '... borrows into the elements of a list that a branch expression gives, ...' 오류다. 가지 식의
  값을 지역 변수에 먼저 둔다.
- `scope` 호출이 준 리스트의 원소를 지역 변수가 잡으면(`v := &firstl(&ys)[0].ns[0]`) 원소 버퍼가 표시되지 않아
  해제된 메모리를 읽을 수 있었다(N-321). 이제 '... borrows into the elements of a list that cannot be found again
  after the statement, ...' 오류다. 리스트를 지역 변수에 먼저 둔다(`r := firstl(&ys)`). 다른 호출의 인자로 쓴
  꼴(`pick(&firstl(&ys)[0])`), 맵의 지역 변수가 아닌 키(`&m[h.name][0]`), 안쪽 리스트의 span을 돌려주는 호출
  (`&spi(&ys)[0].ns[0]`, `spi`가 `a[0].span()`)도 같다(N-323). 가지 안의 같은 꼴은 '... borrows into the elements
  of a list in a branch that cannot be found again after the statement (a computed index or a call), ...' 오류다(계산
  인덱스의 가지 오류도 이 문구로 바뀌었다). 가지 안에서 `switch` 캡처나 계산 인덱스의 리스트를 빌려주는 `scope` 호출
  (`&pk(&ys[i]).ns[0]`)과 안쪽 리스트의 span을 주는 가지(`(if (c) spi(&ys) else spi(&zs))[0]`)도 이 오류다. 가지가 주는
  리스트의 span(`(if (c) ys[0].span() else zs[0].span())[0]`)은 그 리스트를 표시해, 복사본으로 원소를 바꾸면 panic한다.
- `scope` 함수가 인자의 리스트 원소 안에 있는 리스트로 빌리면(`fn (scope &H) fst() -> scope &It: return
  &self.es[0].items[0]`, `a[0].kids.span()`, `&cs[0][0]`) 호출 쪽은 맨 위 리스트만 표시해, 그 결과를 잡은 지역 변수가
  복사본으로 바꾼 안쪽 리스트의 해제된 메모리를 읽을 수 있었다(N-325). 이제 그런 함수의 결과를 지역 변수나 루프가 잡으면
  '`h.fst()` can borrow into a list inside an element of a list or a vector that `fst` is lent, which the call does not
  mark, ...' 오류다. 벡터 필드 안의 리스트(`&e.vs[0][0]`)도 호출이 표시하지 않아 같다(N-326). 판정은 함수 본문의
  `return`에서 정하고(다른 `scope` 호출을 거치면 그 함수를 따라간다), 잡지 않고 쓰는 호출(`print(h.fst().ns[0])`)은
  그대로다. 안쪽 리스트를 지역 변수에 먼저 둔다(`its := h.es[0].items`). 루프 · `switch`가 결과를 바로 잡는 꼴(`for
  h.fst() |&v|`, `for h.fst().ns |&v|`, `switch h.fst(): case .a |it|`)은 빠져 있었다(N-332). 돌려준 span을 도는 루프는
  그 버퍼를 표시하므로 버퍼의 주인까지 안쪽일 때만 오류다. trait 메서드를 거치면 구현 타입을 찾지 못해 놓쳤고(N-331),
  `str`이나 `Map[str, int]`를 가진 인자는 판정이 안쪽 리스트로 잘못 봐서 거부했다(N-333). 리스트 원소를 돌려주는
  `scope` 호출을 거쳐 그 원소 안의 리스트로 빌리는 합성(`return &self.e0().items[0]`, `it0(h.e0())`, `h.e0().it0()`)도
  놓쳤다(N-330). 이제 앞은 같은 오류, 호출 쪽 합성은 '`it0(h.e0())` is lent a list inside an element that `e0` returns,
  which no call marks, ...' 오류다. `e := h.e0()`로 먼저 받으면 검사된다.
- trait의 default method가 `scope` 결과를 돌려주면(`fn via() -> scope &It: return self.fst()`) 타입에 복사한 메서드가
  수신자를 `scope` 매개변수로 두지 않아, `v := b.via()`가 `b`의 리스트를 표시하지 않았다(N-335). 이제 `b.fst()`와
  같이 표시하고, 본문의 `return`은 `self`가 빌리는 것을 가리켜야 한다. 다른 `scope` 매개변수를 둔 default method
  (`fn via(scope o &It) -> scope &It`)는 `return self.fst()`가 '... must point to what the `scope` parameter `o`
  borrows.' 오류다(보안 리뷰). default method가 가지 식이나 `?else`를 돌려주면(`return if (k == 0) self.fst() else
  self.fst()`) 같은 본문의 타입 메서드와 달리 거부했고 문구에 숨은 이름 `$self`가 드러났다(N-342). 이제 허용하고 문구는
  `self`로 적는다.
- 맨 위 리스트의 span을 주는 `scope` 호출의 원소를 돌려주는 함수(`return &self.all()[0]`, `all`이 `self.es.span()`)를
  지역 변수가 잡으면 '... can borrow into a list inside an element ...'로 거부했다(N-341, N-330 회귀). 그 원소는 호출이
  표시하는 리스트 안에 있으므로 이제 허용한다.
- `scope` 호출이 돌려준 빌림을 지역 변수에 담지 않고 바로 인자로 넘기면(`h(1, t.fm())`, `h(&t.fm().*)`, span
  `hs(t.fs())`) 그 빌림이 든 리스트를 호출 동안 표시하지 않아, callee가 사본으로 원소를 바꾸면 해제된 메모리를
  읽었다(N-241). 이제 지역 변수처럼 표시해 panic한다. 전역 참조를 `scope` 인자로 넘긴 결과를 지역 변수에 담으면
  (`r := fstp(gp)`, `gp ^P`) 호출이 잡은 참조 사본이 문장과 함께 끝나 표시할 수 없었다. 이제 '`gp` borrows into the
  elements of a list that cannot be found again after the statement, ...' 오류다. `q := gp`로 먼저 받으면 검사된다.
  리뷰에서 나온 남은 꼴도 막았다: 결과 아래의 자리 · span(`h(&t.fit().ns[0])`, `hsp(t.fit().ns.span())`, N-346),
  배타 결과 `&&int`(N-345), 전역 참조 수신자 `h(1, gp.fm())`(N-347), 리터럴 · 지역 참조 필드 · 람다가 잡은 참조 수신자를
  바로 넘기는 꼴(N-349 ~ N-351), 재귀 원소 타입의 span(N-344), 옵션 전역 · 전역 필드의 참조(`fstp(gq.?)`, N-348).
- `scope` 호출이 돌려준 원소의 필드 리스트를 도는 루프(`for g0(&g).ns |&x|`, `for b.fst().ns |&x|`)가 호출이 빌린
  리스트를 표시하지 않았다(N-337). trait 객체를 거친 `scope` 호출(`d.it(&e)`의 `scope e`, `fn viad(scope d
  &Dyn[Fst])`의 `viad(&b)`)도 표시가 없었다(N-339). 이제 사본으로 원소를 바꾸면 panic한다.
- 가지 식의 빌림을 지역 변수가 잡을 때 고르지 않은 갈래의 경로를 다시 읽던 panic을 고쳤다(N-220).
  `o := if (i < 1) &xs[i][0] else &d`가 `i`가 9일 때 'The index 9 is out of bounds.'로 죽었다. 이제 각 갈래가 끝날 때 숨은
  `_branch` 지역에 번호를 쓰고, 표시는 그 갈래가 돌았을 때만 경로를 읽는다(`if` · `switch` 식, `?else` · `!else`). 가지가
  맵 항목을 빌리는 꼴(`&(if (m.contains(key)) &m[key] else &zs)[0].ns[0]`)도 오류(N-320) 대신 받는다.
- 가지 식을 인자로 바로 넘기면(`g(if (b) &xs[i].ns[0] else &d)`, span도) 표시가 없어 callee가 사본으로 바꾸면 해제된
  메모리를 읽던 구멍을 막았다(N-234). `scope` 호출의 인자가 가지 식인 꼴(`v := &first(if (k == 0) &a else &b).ns[0]`)도
  같다(N-336). 둘 다 그 갈래가 돌았을 때만 경로를 읽는다. 보통 인자처럼 자리를 담은 원소만 표시한다. 가지 인자 뒤의
  인자가 코드를 돌리면(`gi(if (k == 1) &xs[0].ns[0] else &d, clob())`) '... but a later argument of this call could
  change the place before the call gets the borrow. ...' 오류이고, 갈래의 계산 인덱스(`&yy[k + 0][0].ns[0]`)는 지역
  변수처럼 오류다.
- 가지 식이 주는 원소 필드 span을 도는 루프(`for (if (k == 0) xs[0].ns.span() else d.span()) |v|`)가 `xs`를 표시하지
  않아 본문이 사본으로 원소를 바꾸면 해제된 메모리를 읽던 구멍을 막았다(N-338). 돈 갈래의 바깥 리스트만 표시한다.
  가지 값의 span · 잘라내기(`(if ...).span()`, `(if ...)[1..]`)와 갈래의 `scope` 호출(`if (k == 0) firsts(&xs) else
  d.span()`, `firsto(&xs) ?else d.span()`)도 같다.
- 가지 식을 거친 `switch` 대상(`switch (if (k == 0) c0(&c) else c1(&c)).*`, `(if (k == 0) &cs[0] else &cd).*`)의 빌림
  캡처가 표시되지 않아 case 안에서 사본으로 원소를 바꾸면 해제된 메모리를 읽던 구멍을 막았다(N-340). 돈 갈래가 빌린
  리스트만 표시한다.
- `scope` 인자로 `?else` · `!else`를 준 결과를 지역이 잡을 때(`v := &first(o ?else &a).ns[0]`, `&first(fl(&b, n) !else
  &a).ns[0]`) 기본값 쪽 리스트를 표시하지 않던 구멍을 막았다(N-356). 값을 준 쪽만 표시한다. 값 쪽이 result 지역이면
  (`r !else &a`) '... cannot be found again after the statement ...' 오류다. 인자로 넘기는 리터럴 안의 가지
  (`gv(V{r: if (k == 1) &xs[0].ns[0] else &d})`)도 돈 갈래의 리스트를 표시한다.
- `scope` 호출 결과에 대한 `switch`(`switch idc(t.c0()).*`, 빌림 수신자 `t &H`의 `switch t.c0().*`)에서 빌리는 case가
  호출이 빌려 준 리스트를 표시하지 않아 본문이 사본으로 원소를 바꾸면 해제된 메모리를 읽던 구멍을 막았다(N-355).
- 원소 안 리스트나 원소 payload로의 배타 빌림을 인자로 넘기면(`setN(&&xs[0].ns[0])`, `setE(&&t.es[0].?)`) callee가
  사본으로 그 원소를 바꿔 해제된 메모리를 읽던 구멍을 막았다(N-354). 바깥 리스트의 그 원소를 호출 동안 표시한다.
  자리가 바로 든 리스트(`&&xs[i]`, `&&xs[i].n`)는 전처럼 표시하지 않는다.
- struct를 빌리는 가지 식을 `scope` 인자로 받은 결과를 지역이나 루프가 소비하면(`v := &d0(if (k == 0) &c else
  &e).ns[0]`, `for dsp(if (k == 0) &c else &e) |v|`) struct 안 리스트가 표시되지 않던 구멍을 막았다(N-357).
  중첩 가지, 빌림을 담은 지역인 가지 값(`pc`), `scope` trait 메서드, 옵션 지역의 `?else`(`oc ?else &e`)도 같다.
  계산한 인덱스의 원소를 빌리는 가지(`&d0(if (k == 0) &cl[k + 0] else &e).ns[0]`, 리터럴의 한 부분도), 지역이 아닌
  옵션의 `?else`(`h.oc ?else &e`), struct 빌림을 주는 `scope` 호출의 `?else`(`fd(&cl, 0) ?else &e`)는 문장 뒤에
  다시 찾을 수 없어 컴파일 오류다('A branch of `if (k == 0) &cl[k + 0] else &e` borrows a place that cannot be
  found again after the statement, ...'). result 지역의 `!else`(`r !else &e`)도 같다. 가지 식의 값을 먼저 지역에
  둔다. 리터럴의 한 부분인 가지(`P2{a: &c, b: if (k == 0) &cl[0] else &e}`)도 검사하고, 값을 바로 만든 옵션
  (`?P2(P2{..})`, `none`)과 struct 빌림을 주는 `scope` 호출(`popt(&c, true) ?else &e`)은 닿는 리스트를 표시한다.
  호출 · 루프가 소비하는 꼴(`for d2(if ...).ns |n|`)은 실행 중에 표시하므로 오류가 아니다. 리터럴 부분인 리스트
  가지(`PL{xs: if (k == 0) &c.its else &e.its}`)와 가지 값인 리터럴 안의 가지(`if (k == 0) P2{a: &e, b: if ...}
  else ..`)도 돈 갈래의 자리를 표시한다. 인자의 옵션 · case에 든 빌림을 돌려주는 가지 안 `scope` 호출
  (`hod(&h) ?else &e`의 `return h.od`)은 함수의 반환으로 판정해 오류다('`hod(&h)` in a branch of `...` can return a
  borrow that its argument holds in an option or a case, ...').
- 빌림만 담는 옵션 · choice의 payload 칸을 빌린 뒤(`p := &w.?`의 `w ?&int`, `switch b: case .r |&x|`) 그 값에
  다른 case를 쓰면(`w = none`) 빌림이 사라진 payload를 가리켜 segfault하던 구멍을 막았다(N-232). 이제 컴파일
  오류다('Cannot borrow `w.?` in place: it is in the payload of an option or a choice that holds borrows and no
  managed value, ...', 'Cannot capture the payload of `b` by borrow: ...'). payload 안쪽 자리(`&w.?.a`, 안의 벡터
  원소), `&&w.?`, 안 벡터의 span(`w.?[..]`), `scope &self` 메서드 수신자(`w.?.slot()`, `w?.slot()`, 제너릭 메서드, 사용자 `@index_addr`)도 같다.
  payload를 복사한다(`p := w.?`, `|x|`). 빌림을 돌려주지 않는 `&self` 메서드(`w.?.get()`)와 원소 읽기(`w.?[0]`)는
  괜찮다. plain data 자리(`case num int`)는 공유로는 빌릴 수 있지만 배타로는 안 된다(`&&b.!n` 뒤 `b = B.r(&m)`이
  다른 case의 빌림 위에 정수를 쓴다).
- case를 담는 원소의 고정 크기 배열(`[2]C`)에서 원소의 case payload를 빌린 채(`switch arr[0]: case .s |&x|`)
  span이나 제자리 재배열로 원소를 바꾸면(`sp.reverse()`, `arr[..].reverse()`, `rev(arr)`, `arr.reverse()`)
  segfault하던 구멍을 막았다(N-233). 이제 그 capture가 리스트 버퍼의 원소처럼 원소 메모리를 표시해, span으로
  원소를 바꾸는 쪽이 panic한다('Cannot change `the order of the elements` while a local borrows `arr[0]`, ...').
  공유 빌림 너머의 재배열(`fn flip(a &[2]C)`), 제너릭 `sort_by_key`, `scope` 함수가 돌려준 span도 같다. 리터럴
  임시값의 span 필드 안을 지역에 빌리는 꼴
  (`t := &W{s: cs.span()}.s[0][0]`)도 해제된 메모리를 읽던 것을 컴파일 오류로 막았다('... borrows into the elements
  of a list that cannot be found again after the statement, ...').
- 리터럴 인자 안의 가지 식이 리스트 원소를 빌리고 그 뒤 필드가 코드를 돌리면(`gvnn(VN{r: if (k == 1) &xs[0].ns[0]
  else &d, n: clob()})`, 바깥 리터럴의 뒤 필드도) 가지 값을 먼저 계산해 `clob()`이 바꾼 원소를 읽던 구멍을 막았다
  (N-362). 뒤 인자와 같은 꼴의 오류다('... but later code of the same argument, such as a later field of a literal,
  could change the place before the call gets the borrow. ...'). 가지 식 뒤에 분석된 호출은 IR 모양과 상관없이 센다.
  프로그램 코드를 돌리지 않고 리스트를 바꾸지 않는 builtin 함수(`str` 복사, 리스트 리터럴, `ys.len()`,
  `name + 'x'`, plain 값의 문자열 템플릿)는 세지 않는다. 리스트를 바꿀 수 있는 builtin(`o: xs.pop()`)은 센다.
  리터럴 필드는 적은 순서가 아니라 타입이 선언한 순서로 돌므로, 타입이 가지 필드보다 먼저 선언한 필드는 괜찮다.
- 다른 리스트 원소 안의 평범한 리스트(`[][]int`의 안쪽)를 지역이나 루프가 빌리면(`r := &o.*[1][0]`, `for o.*[1] |x|`)
  바깥 버퍼만 표시해, 빌림을 거쳐 안쪽 버퍼를 해제하거나 옮기면(`p.* = {}`, `p.append(v)`) 해제된 메모리를 읽었다
  (N-239). 이제 안쪽 버퍼도 표시하고 그 해제 · 이동을 검사해 '... Cannot change `the elements of a list` while a local
  borrows ...'로 panic한다. 평범한 원소의 쓰기는 검사하지 않고, 표시가 없을 때 해제 비용은 명령 하나다. 안쪽 리스트의
  span(`s := o.*[1].span()`, `for o.*[k + 1].span() |x|`), `scope` 함수가 돌려준 빌림(`first(&o.*[1])`), 안쪽 리스트를
  빌린 지역을 거친 원소(`q := &o.*[1]; r := &q.*[0]`), 안쪽의 벡터 원소(`[][][2]int`)도 표시한다. 경로를 다시 읽을 수
  없으면(`r := &o.*[k + 1][0]`) 지역이 가진 빌림으로 표시하고, 빌림이 다른 값 안에 있으면 '... borrows into the
  elements of a list inside an element of another list, and the inner list cannot be found again after the statement,
  ...' 오류다.
- 다른 리스트 원소 안의 관리 원소 리스트를 span으로 지역에 담으면(`s := o.*[1].span()`, `o &[][]str`) 빌림을 거친
  안쪽 리스트의 해제 · 성장(`p.* = {}`, `p.append(v)`) 뒤에 해제된 메모리를 읽었다(N-369). 이제 버퍼 헤더를 표시해
  '... Cannot change `the elements of a list` while a local borrows ...'로 panic한다. span을 거친 쓰기는 그대로 된다.
  제자리에서 원소를 없애는 연산(`p.pop()`, `p.clear()`, `p.remove(i)`, `p.size_down(n)`)도 헤더를 검사한다. 경로를
  다시 읽을 수 없으면(`hh.elems()[0].tags.span()`) span이 원소를 표시한다.
- N-239의 남은 꼴도 표시한다: 안쪽 리스트를 빌린 지역을 거친 span · 필드(`q.*.span()`, `&q.xs[0]`), 프로그램 `scope`
  함수나 가지 식이 주는 것의 루프(`for first(&o.*[1]) |x|`, `for (if (k == 0) a else b) |x|`), 바깥 리스트를 빌려
  받아 안쪽을 돌려주는 `scope` 함수의 결과를 담은 지역(`r := first(o)`). 리뷰 후속으로 결과의 view · 중첩 호출 · 가지
  (`&pick(o, 1)[0]`, `id(first(o))`, `if (k == 0) first(o) else ...`), 관리 원소 span 결과(`s := pick(o, 1)`, `[&]str`),
  지역의 필드 · 옵션 · 벡터를 거친 빌림(`b.q.span()`, `q.?.span()`, `q.v[0].span()`), trait 메서드와 `.span()`을 건
  결과의 루프도 표시한다. 그런 결과를 struct 필드 · 옵션 · payload에 담아도(`W{p: first(o)}`, `scope ?&int`) 그 빌림을
  표시하고, 벡터 원소처럼 표시가 읽을 수 없는 자리면 '`t` keeps what `first` returns, which can point into a list inside
  an element of a list that it is lent, in a value whose borrows cannot be marked. ...' 오류다.
- 지역이 `scope` 호출 결과를 담을 때 결과가 가리키는 곳을 직접 표시하므로, 리스트 원소 안의 리스트를 돌려주는 호출도
  지역에 담을 수 있다(N-343, `v := h.via()`, `idi(&g.g0().ns[0])`, `it0(g.fldl())`). 전에는 '... is lent a list inside
  an element that `g0` returns, which no call marks, ...' · '... can borrow into a list inside an element of a list or a
  vector that `two` is lent, which the call does not mark, ...' 오류였다.
  가지 식의 값이 `scope` 결과를 담은 struct여도(`if (c) W{a: fa(o)} else W{a: fb(q)}`) 그 빌림을 표시한다(전에는 해제된
  메모리를 읽었다).
  리스트 원소를 빌려 준 `scope` 호출이 그 원소의 평범한 리스트로 돌려준 빌림(`vf(&hs.*[0])`의 `&h.fs[0]`), 벡터 필드 ·
  map · trait 객체 안의 리스트로 돌려준 빌림도 지역이 표시한다(전에는 해제된 메모리를 읽었다). 안쪽 리스트를 가리킬 수 있는
  trait 객체 빌림(`&Dyn[Sh]`)은 표시할 수 없어 지역에 담으면 '`d` holds a borrow of a trait object that can point into a list
  inside an element of a list that `one` is lent. ...' 오류다(깨지는 변경, 전에는 해제된 메모리를 읽었다). 빌림 지역 · span ·
  옵션으로 리스트 원소를 빌려 준 호출(`vf(h)`, `vs(hs.*.span())`, `vf(&s[0])`)과 trait 객체로 바꾼 결과
  (`var d &Dyn[Sh] = onesq(o)`)도 같다. 매개변수 자체를 빌려 준 호출(`shape(p)`, `self.mshape(0)`)은 호출자가 그 빌림과
  리스트로 가는 길을 검사하므로 원소로 보지 않고 받아들인다. 루프 capture(`for ps.* |&q|`의 `shape(q)`)는 그대로 오류다.
- 전역 참조를 `scope` 인자로 넘긴 결과를 지역 변수에 담을 때, 함수가 리스트 원소 안을 돌려주지 않아도
  (`c := cnt(gp)`, `cnt`는 `&t.n`을 돌려줌) `P`에 리스트의 리스트가 있으면 '... cannot be found again ...'로
  거부했다(N-352). 이제 본문 검사 뒤 함수 요약(`Func.scope`)을 보고, 원소 안을 돌려줄 수 있을 때만(다른 함수를 거쳐도)
  거부한다.
- capture 밖에서 벡터 원소의 case payload를 빌린 것(switch 값 `p := switch arr[0]: case .s |&x| => x`, `scope` 호출
  결과 `p := pay(&arr[0])`, 같은 호출의 인자 `g(&arr[0].!s, &arr)`)은 표시가 없어 재배열 뒤 다른 case를 읽던 구멍을
  막았다(N-366). 지역은 원소를 마지막 사용까지, 호출은 도는 동안 표시해 재배열이 panic한다. 리스트처럼 원소 전체를
  빌린 지역(`e := &arr[0]`)이 살아 있는 동안의 `arr.reverse()`도 panic한다. 빌림 매개변수 · `self` 필드 뒤의 벡터도
  같고(`pay(&a[0])`, `pay(&self.arr[0])`), 계산한 인덱스의 원소(`&arr[i].!s`)는 벡터 전체를 표시한다. 같은 문장의 뒤
  호출이 먼저 재배열할 수 있으면(`a, k := &arr[0], rev(sp)`) '... borrows into a case element of a vector. A later
  call or change in this statement could reorder the vector before the borrow is checked. ...' 오류다. 벡터를 가진 값을
  빌려 준 `scope` 함수의 결과(`p := fst(&arr)`, `p := w.first()`, `g(fst(&arr), &arr)`)와 필드 · 빌림의 빌림을 거친
  벡터(`q.a[0]`, `b.*[i]`)도 표시한다(N-367). 함수가 원소의 span을 돌려주면 표시하지 않는다.
- `scope` 호출이 인자의 맵 값 안 리스트 원소를 빌려 주면(`fn (scope &T) fst() -> scope &int: return
  &self.m['a'][0][1]`) 그 원소를 표시하지 않아 사본의 쓰기 뒤 해제된 메모리를 읽던 구멍을 막았다(N-240). 벡터 꼴처럼
  '... can borrow into a list inside an element of a list or a vector that `fst` is lent, ...' 오류다.
- `scope` 함수가 인자의 옵션 · case 필드에 든 빌림을 돌려주면(`fn hodd(scope h &HH) -> scope &D: return h.od.?`,
  `od ?&D`) 그 빌림 너머의 리스트를 어느 호출도 표시하지 않아, 결과 안으로 빌린 지역(`v := &dd(hodd(&h)).ns[0]`,
  `&self.q.?.rows[0][1]`를 돌려주는 `t.fst()`)이 사본의 원소 교체 뒤 해제된 메모리를 읽던 구멍을 막았다(N-365).
  이제 '`dd(hodd(&h))` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which
  the call does not mark, ...' 컴파일 오류다. 옵션 매개변수 자신의 payload 안으로 빌리는 함수(`fn d3(scope p ?P2)`의
  `&p.?.b.its[0]`)는 그 자리에서 만든 리터럴(`d3(?P2(P2{..}))`)만 받고, 필드나 지역의 옵션(`d3(h.op)`, `d3(op)`)은
  같은 오류다. 그 빌림을 먼저 지역에 꺼낸다(`d := h.od.?`, 그다음 `&dd(d).ns[0]`). 자기 옵션 매개변수의 payload를
  돌려주는 함수(`fn unw(scope o ?&D) -> scope &D: return o.?`)에 필드 · 지역의 옵션을 넘긴 꼴(`&dd(unw(h.od)).ns[0]`,
  가지 안 `unw(h.od)`)과, 메모리를 가진 payload 안의 빌림(`o ?HB`, `HB{d &D, xs []int}`의 `h.o.?.d`)도 같다. 가지
  값인 리터럴의 필드 읽기(`(if (j == 0) P2{..} else P2{..}).b`)는 가지들이 담은 것을 표시한다.
- 함수가 `scope` 인자 안의 빌림을 다른 빌림 인자 뒤에 저장하면(`fn sts(dst &&Bp, scope xs &[]It)`의 `dst.p =
  &xs[0].ns[0]`) 호출자가 `xs`로 넘긴 리스트를 표시하지 않아, 사본으로 원소를 바꾸면 `dst`가 해제된 메모리를 읽던
  구멍을 막았다. `dst` 뒤 지역이 쓰이는 동안 리스트를 표시한다. `dst`가 원소 안을 가리킬 수 없는 빌림만 담으면
  (`Bs{p &str}`) 표시하지 않고, 리스트 가지 식(`if (k == 0) &b else &b2`)은 돈 갈래의 리스트를 표시한다. `?else`의 값 쪽에서 이렇게 저장한 빌림도
  기본값 쪽이 돌았을 때 표시가 빠지지 않는다.
- 빌림을 지역에 두는 문장이 그 빌림의 리스트에 이르는 지역도 바꾸면(`v, p = &first(p).ns[0], &c`, `v, o =
  &first(o ?else &a).ns[0], none`) 표시가 문장 뒤의 다른 리스트를 읽어, 원래 리스트를 사본으로 바꿀 때 해제된 메모리를
  읽거나 맞는 프로그램이 panic했다. 이제 컴파일 오류다('`v` keeps a borrow into the elements of a list that `p`
  reaches, which the same statement changes, ...'). 지역의 필드를 바꾸는 꼴(`v, h.p = &first(h.p).ns[0], &c`)도
  같다. 지역을 다른 문장에서 바꾼다. 빌림이 지나지 않는 필드(`v, h.n = &h.items[0].ns[0], 7`)와 `&&xs` 인자
  (`it := firstm(&&xs)`)는 바꾸는 것으로 치지 않는다.
- 루프나 `switch` case가 `scope` 호출 결과 안 리스트의 원소를 읽으면(`for fh(&hs).its[0].ns.span() |v|`, `switch
  xc(&x).cs[0]:`의 `|&it|`) 그 원소를 사본으로 바꿀 때 해제된 메모리를 읽었다(N-358). 지역이 잡는 꼴과 같이 컴파일
  오류다('... is in the elements of a list that cannot be found again after the statement, ...'). 리스트를 먼저 지역에
  둔다.
- 리스트를 알 수 없는 가지 식(옵션 필드 `h.o ?else &a`, 원소 `os[1] ?else &a`, 안쪽 리스트를 주는 호출 `inner(&os,
  n) ?else &a`, 재귀 원소 타입의 호출 `kidsof(&ns, n) ?else &da`)을 `scope` 호출에 넘기고 결과를 지역이나 루프가
  잡으면 표시가 빠져 해제된 메모리를 읽었다(N-359 · N-360 · N-361). 이제 컴파일 오류다('... gives a list that a branch expression cannot tell, ...'). 가지 식의 값을 먼저 지역에
  둔다.
- 리스트 원소 빌림을 담은 리터럴을 값 인자로 넘기면(`gv(V{r: &xs[0].ns[0]})`) 호출 동안 원소가 표시되지 않아, callee가
  사본으로 원소를 바꾸면 해제된 메모리를 읽었다(N-363). 이제 `&xs[0].ns[0]` 인자처럼 표시한다. 리터럴에서 읽은 필드
  (`gr(V{..}.r)`), 변환(`gov(?V(V{..}))`), 리터럴 수신자(`V{..}.show()`)와 그 안의 가지 식, 가지 식인 수신자
  (`(if (k == 1) V{..} else V{..}).show()`)도 같다.
- 지역 struct의 참조 필드에 `scope` 메서드를 부른 결과를 지역이 잡으면(`r := hd.r.fm()`, `hd := H{r: ^P{rows: rs}}`)
  표시가 빠져, 사본으로 원소를 바꾸면 해제된 메모리를 읽었다(N-350). 이제 `hd.r`에서 다시 읽어 표시한다. 람다가
  잡은 참조(`fn(): r := p.fm()`)도 같다(N-351).
- 빌림 커서가 제가 닿는 리스트의 원소 안으로 걸어가면(`cur = &cur.kids[0]`, `cur = kid(cur)`, 옵션 커서
  `cur = &cur.?.kids[0]`) 표시가 대입 뒤의 `cur`로 리스트를 다시 읽어, 루프에서는 해제된 메모리를 읽고 깊은
  경로에서는 거짓 panic이 났다(N-364). 이제 컴파일 오류다('`cur` is set to a borrow into the elements of a list that
  it reaches itself, ...'). 커서는 참조(`^T`)나 인덱스로 둔다. 참조 뒤 자리로 걷는 커서(`cur = &cur.next.?.*`)도
  같은 오류이고('... is set to a borrow of a place behind a reference that it reaches itself, ...'), 참조 뒤 자리를
  잡으며 그 루트 지역을 같은 문장에서 바꾸는 꼴(`cur, q = &q.next.?.*, &s.*`)도 오류다. 같은 문장이 빌림의 루트를 바꾸는 오류 문구는 이제
  빌림을 가진 지역(`v`)을 가리킨다.
- `scope` 결과를 바로 인자로 넘기는 꼴의 남은 구멍을 막았다(N-353): builtin이 겹친 자리(`t.fit().ns.span()[1..]`),
  옵션 · 컨테이너 결과(`ho(t.fit())`, `hv(t.vw())`), 빌림 수신자(`hn(t.n0())` of `t &P`). 빌려 준 리스트의 원소 안
  리스트로 빌리는 결과는 지역 변수처럼 '`t.g()` can borrow into a list inside an element ..., so the borrow cannot be
  checked while the call that takes it runs. ...' 오류다. 배타 결과도 같다(`setN(t.n0())` of
  `&&self.es[0].items[0].ns[0]`). 배타 결과를 바꾸는 함수에 넘기면(`repE(t.el())`, 재귀 타입의 `repK(n.kl())`) 맞는 쓰기가
  panic하던 오탐(`2150c15d`)도 고쳤다. 리스트 원소를 `-> scope &Dyn[T]`로 돌려주는 메서드(`&self.es[0]`)를 안쪽 리스트로
  잘못 보고 거부하던 것도 풀었다.
- 가지 span을 `scope` 호출에 넘기거나(`first(if (k == 0) cube[k + 1].span() else ...)`, N-329 회귀) 가지 식을 `switch`가
  잡거나(`switch (if (k == 0) d.ch() else ...)`, N-332), 원소 필드 리스트의 span을 값으로 도는 루프(`for
  xs[0].ns.span() |v|`, N-334)가 빠져 있었다. 이제 오류이거나 panic한다. 빌림 루프처럼 버퍼 전체를 표시하므로, 도는
  원소가 아닌 다른 원소를 복사본으로 바꿔도 panic한다.
- `for`가 `scope` 호출이 준 리스트나 계산 인덱스의 리스트를 돌면(`for firstl(&ys) |&it|`, `for rows[k - 1] |&r|`)
  그 버퍼가 표시되지 않아, 본문에서 복사본으로 원소를 바꾸면 캡처에서 빌린 자리가 해제된 메모리를 읽을 수 있었다
  (N-324). 이제 루프가 버퍼를 표시해 그런 쓰기는 panic한다. span을 값으로 도는 루프(`for us[k + 0].span() |it|`, 가지가
  주는 span, trait 메서드가 준 span)도 span이 가리키는 버퍼를 표시한다(N-327). 리스트 원소 안의 리스트를 도는 루프(`for
  xs[0].ns |&v|`)는 원소가 메모리를 갖지 않는 리스트(`[]int`)면 바깥 리스트 `xs`도 표시하지 않았다(N-334). 이제 표시해,
  본문에서 복사본으로 `xs[0]`을 바꾸면 panic한다.
- 가지가 주는 span의 원소를 지역 변수가 잡으면(`&(if (k == 0) hh.items() else h3.items())[0].ns[0]`, `r.span()`, 지역
  span `sp`) 그 리스트가 표시되지 않아 해제된 메모리를 읽을 수 있었다(N-328). 이제 가지마다 span의 리스트를 표시해
  복사본으로 원소를 바꾸면 panic한다. 리스트를 정할 수 없는 span 가지(`(o ?else ys[0].span())[0]`)는 '... borrows
  into the elements of a list that a branch expression gives, ...' 오류다. span 값을 그대로 잡는 것(`sp := if (i > 0)
  rows[i - 1].span() else dflt.span()`, `s := pick(xs)`)은 그 리스트의 주인이 표시될 때 허용된다. 뒤 문장에서 `sp`를 거쳐
  빌리면 그 버퍼가 표시된다(N-329). 주인까지 안쪽이면(`h.aa[0].bs[0].items.span()`을 돌려주는 함수, 가지의
  `cube[k + 1][0].span()`) 오류다.
- 가지 식이 준 리스트의 경로에 맵 항목이 있으면(`&(if (m.contains(key)) &m[key] else &zs)[0]`) 오류다. 표시가
  안 돈 가지의 키를 다시 찾아 'The map does not have this key.'로 panic할 수 있었다.
- 가지 식의 조건 안에서 리스트 원소를 빌리고 뒤에 호출이 오면(`if (cnt3(o?.pick(&ys[0][0])) > 0) &a else &b`) 값을
  잡는 지역 변수와 무관한데도 'A later call or change in this statement could replace the element ...' 오류가 나던
  문제를 고쳤다(N-322).
- 두 가지의 자리가 같은 리스트에 있는 배타 빌림(`w := if (c) &&ys[0][0] else &&ys[1][0]`)이 선언에서
  'Cannot borrow ... exclusively while a local borrows ...'로 panic하던 문제를 고쳤다.
- 컴파일 시간 매개변수의 인자 같은 컴파일 시간 식이 지역 변수를 읽으면 'Cannot find the symbol `n`.' 대신 '`n` is a
  local, so its value is not known at compile time.'로 알린다(N-313).
- 지역 변수가 빌림 호출 결과 안의 자리(`v := &inner(&ys[k + 0][0]).*`, `&same(&ys[k + 0][0]).ns[1]`), trait 메서드의
  빌림, 빌림 호출 결과의 필드를 잡으면 계산된 인덱스를 잡지 않아, 리스트를
  나눠 가진 `xs`의 원소를 바꾼 뒤 해제된 메모리를 읽던 것을 고쳤다(N-318). 이제 'Cannot change `xs[0][0]` while a local
  borrows ...'로 멈춘다.
- 컴파일 시간에 도는 함수에서 `-` · `~`의 피연산자가 런타임처럼 기대 타입으로 넓혀진다(N-316). `int` 매개변수에 준
  `-g32() * 1000000000`이 런타임은 -3000000000인데 `const W = w()`는 'Integer overflow.'였다.
- 빌림을 돌려주는 호출 인자가 뒤 인자보다 늦게 돌던 것을 고쳤다(N-223 일부, N-136). `xs[1].join(first(&other), second())`가
  `second`를 먼저 불렀고, `R.xs.append(viewx(&loc))`에서 `viewx`가 `R`을 바꾸면 값이 옛 객체로 갔다. 빌림 자리의 인덱스 ·
  키(`twor(&rs[pr(0)], pr(1))`)도 제 차례에 계산한다.
- 괄호 친 호출이나 호출을 품은 식 인자(`k((b3()))`, `k(b3() + 1)`)도 맨 호출 인자(`k(b3())`)처럼 타입으로 모호성을
  검사한다(N-310, 깨지는 변경). 전에는 `fn k(a int)` · `fn k(a ?byte)`에서 선언 순서로 첫 후보를 골랐다. 컴파일 시간 호출은
  N-275부터 이미 그랬다.
- 함수 본문의 `meta.log(x)`가 코드 생성기 내부 오류('Internal error: the code generator does not cover `call of a function` ...')로
  끝나던 것을 분명한 컴파일 오류로 바꿨다(N-315): '`meta.log` runs only at compile time. Write `#meta.log(...)` to run it when
  the code compiles.' 값을 돌려주는 `meta.enum_case` · `meta.enum_values`도 같고(전에는 내부 오류, 'Expected a compile-time value.',
  컴파일러 segfault), 힌트는 `#{meta.enum_case(...)}` 꼴이다.
- 컴파일 시간 함수 안의 `meta.choice_tag`가 payload가 struct인 choice를 새던 것을 고쳤다(N-314).
- 컴파일 시간 호출에서 추론하는 템플릿 후보가 struct 인자를 받은 뒤 다음 인자에서 맞지 않으면 그 struct가 새던 것을
  고쳤다(N-311). `fn v(a %T, b int)` · `fn v(a %T, b str)`에 `const A = v(mks(), ab())`가 Debug에서 'leaked ...'를 찍었다.
  값 수신자 템플릿 메서드(`fn (Box) get(a %T, b int)`)를 컴파일 시간에 부르면 'Double free.'로 죽던 것도 함께 고쳤다.
- 템플릿이 섞인 오버로드도 리터럴의 두 번째 뜻을 마지막에 시도한다(N-312, 깨지는 변경). `fn v(a %T, b int)` ·
  `fn v(a %T, b str)`에서 `v(s, 'y')`가 `'y'`를 rune으로 받아 `b int`를 골랐는데, 이제 템플릿 없는 집합처럼 `b str`을 고른다.
  정수 리터럴과 정수 리터럴 식도 `float`보다 `int` 후보가 먼저다(`n(a %T, b float)`이 먼저 선언돼도 `n(1, 3)`은 `b int`).
  그래서 `numeric`의 스칼라가 왼쪽인 연산자(`+ - * / **`, `float` · `f32` 배열)에서 `(7 / 2) + a`가 `4.5`에서
  `a + (7 / 2)`와 같은 `4.0`이 됐다(`(7 / 2) * a`는 `3.5`에서 `3.0`). `2 + a` 같은 맨 리터럴은 값이 같다.
  템플릿이 그 인자의 타입을 추론하는 자리(`byte('/')`, `fn f(a %T)`)는 예전처럼 선언 순서를 따른다.
- 컴파일 시간 오버로드 호출에서 호출을 품은 큰 인자(`h(bump(&&n) + 0)`, `h(-bump(&&n))`, `h(P{x: bump(&&n)})`)와 템플릿 후보가
  받는 호출 인자도 한 번만 평가한다(N-275). 전에는 후보마다 다시 평가해 부작용이 여러 번 일어났고(`const W = w()`가 런타임과
  달랐다), step도 두 번 셌다.
- 연산자 왼쪽의 `str` · `^T` · `Func` 전역 변수(또는 `^T` 뒤의 그런 필드)는 오른쪽 호출보다 먼저 읽는다(N-80). 전에는
  `Name = Name + cat(Name, rename())`이 `rename`이 바꾼 `Name`을 왼쪽에 썼고(`zzza3`), `Name == rename()`도 새 값과 비교했다.
  메서드 호출(`Name.concat(f())`)은 지금처럼 수신자를 인자 뒤에 읽는다.
- `void`를 돌려주는 호출을 인자로 넘기면 뒤 인자보다 먼저 실행된다(N-81). 전에는 `take(note('a'), noteS('b'), noteI('c', 1))`이
  'bac' 순서로 돌았고, `void` 인자 안에서 멈춘 fiber를 취소하면 뒤 인자의 문자열이 샜다.
- 지역 변수가 같은 이름의 최상위 `const`를 가리면, 컴파일 시간에 값이 필요한 자리도 지역 변수를 본다(N-304). 전에는
  `const s = 5` 뒤 함수 안의 `s := 'abcd'`가 있어도 `g(s, 3)`(`fn g(%N int, x int)`), 지역 `const K = s`, 배열 길이
  `[s]int`가 조용히 `5`를 읽었다. 이제 셋 다 'The local `s` hides the top-level `s` here, ...' 컴파일 오류이고, `g`에 실행 시간 판이 있으면 그리로 간다.
  지역 함수 값이 가린 함수 이름도 같다. 타입 자리의 이름은 가리지 않는다. 지역 `const`는 이제 선언한 자리에서 값을 계산한다. 깨지는 변경이다.
- 컴파일 시간 매개변수(`%T type`, `%N int`)를 둔 오버로드에 컴파일 시간에 평가할 수 없는 인자(지역 변수, 람다,
  `{x: 1}`)를 넘기면 다음 오버로드로 간다(N-186). 전에는 `fn g(a str, b ?int)`가 곁에 있어도 `g(s, 3)`이 'Cannot find the
  symbol `s`.'로 끝났다. 평가하다 실패한 인자(`10 / K`에서 `K`가 0)는 그대로 컴파일 오류다. 템플릿이 타입 매개변수를 오버로드된 호출에 넘기는 `g(T, 1)`도 `%T type` 판으로 간다(N-188). 전에는 'A
  compile-time value of the type `type` cannot be expanded here.'였다.
- 타입 인자를 준 함수 템플릿이 돌려준 빌림도 검사한다(N-297). `r := first[int](&p)` 뒤에 `p.xs`를 바꾸면 이름으로 부를 때처럼
  'This needs exclusive access to `p`, but another borrow of it is alive.'다. 전에는 통과해서 해제된 메모리를 읽었다. 그런 호출의
  결과를 `scope` 빌림으로 돌려주는 맞는 함수는 'Cannot tell which value the returned borrow points into.'로 거부됐고, 이제 된다.
- 세션(REPL)에서 실패한 입력의 `use` 별칭이 다음 입력에 남지 않는다(N-289). 전에는 그 이름을 읽으면 'switch on corrupt
  value' panic이나 'Internal error'가 났다.
- 타입 인자를 준 함수 템플릿을 컴파일 시간에 부를 수 있다(N-293): `const K = id[int](1)`, 배열 길이 `[id[int](3)]int`. 전에는
  'Unsupported index_expr' 오류였다.
