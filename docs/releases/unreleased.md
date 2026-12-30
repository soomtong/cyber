# 0.5.17 이후 변경 (미릴리스)

0.5.17(2026-12-27) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 문서

- 표준 모듈마다 한 장짜리 페이지를 더했다(`docs/std/`, `libc`를 뺀 27개). 용도, 주요 API, 틀리기 쉬운 곳(gotcha), 그 모듈을
  쓰는 예제를 적는다.
- `cyber doc --std <module>`이 그 페이지를 출력하고, `cyber doc --std`는 모듈 목록을 낸다.
- 문서 사이트의 `std/` 아래에 같은 페이지가 있고 상단 메뉴 `Modules`로 들어간다.

## 성능

- 내장 · 표준 모듈은 함수 본문을 프로그램이 닿을 때만 파싱한다(`docs/decisions/project_lazy_body_parse.md`). 시작 CPU
  시간이 `print(1)` 10.2%, `use os` + `print(1)` 11.9%, `examples/fmt.cy` 2.1%, `examples/word_count.cy` 1.9% 줄었고,
  최대 메모리가 약 1 MiB 줄었다.
  - 닿지 않은 본문의 구문 오류는 실행에서 보고되지 않는다. `cyber check`와 LSP(오류 복구)는 그대로 모든 본문을 파싱한다.
  - C API: `cl_mod_std`로 표시한 모듈도 같다. `cl_mod_lazy_bodies`만 부른 모듈은 전처럼 모든 본문을 파싱한다.
- 릴리스 빌드(ReleaseSafe)가 32바이트보다 큰 객체와 리스트 버퍼를 잡거나 놓을 때 메모리를 `undefined` 값으로 채우지 않는다.
  `+=`로 문자열을 5만 번 늘리는 벤치(`string/append`)가 60%, 정수 백만 개를 리스트에 넣는 `for/for`가 8% 빨라졌다.
  Debug 빌드와 trace 빌드는 해제한 메모리를 다시 쓰는 결함이 드러나도록 그대로 채운다.
- 컴파일이 빨라졌다(성능 계획 3단계). 문자열 복사 쌍을 지우는 패스(`src/mir_pair.zig`)가 인라인된 매개변수의 별칭을 접을
  때마다 함수 몸 전체를 훑었다. 이제 지역 변수마다 그것을 쓰는 블록을 한 번 모아 두고 그 블록만 본다. 만들어지는
  바이트코드는 같다. 스크립트가 시작하기까지의 CPU 시간이 `examples/table_convert.cy` 9.2%, `examples/fmt.cy` 6.7%,
  `examples/word_count.cy` 2.3% 줄었다.
- `[]T(n, v)`처럼 같은 값으로 채운 리스트를 만들 때, 참조가 없는 원소는 네이티브 코드로 채운다. `[]float(1000000, 0.0)`이 3.1
  ms에서 0.3 ms로 줄었다.
- 토큰화가 주석을 한 번에 건너뛰고, 키워드일 수 없는 이름은 키워드 표를 찾지 않는다. 내장 모듈을 읽는 시간이 줄어
  `print(1)`만 하는 스크립트도 1 ~ 2% 빨리 시작한다.
- 내장 · 표준 모듈의 hook과 런타임 지원 함수(이름이 `@`로 시작하는 것: `Scope.@deinit`, `@scope_new`, 빌림 표시 등)도
  프로그램이 닿을 때만 검사하고 만든다. 전에는 쓰지 않아도 모두 만들어 `print(1)` 하나에 함수 141개를 만들었고, 이제
  37개다. 시작 CPU 시간이 `print(1)` 23.5%, `use os` + `print(1)` 18.8%, `examples/word_count.cy` 5.8%,
  `examples/fmt.cy` 3.7%, `examples/table_convert.cy` 3.3% 줄었다(`docs/decisions/project_lazy_hook_bodies.md`).
  - C API: `cl_mod_lazy_bodies`로 불러온 모듈의 `@`로 시작하는 함수도 이제 닿을 때만 검사한다. 쓰지 않는 hook의 본문
    오류는 보고되지 않는다. 오류 복구(`cl_vm_set_error_recovery`)는 그대로 모든 본문을 검사한다.
  - trait 구현 메서드도 프로그램이 그 타입의 trait 객체(`^Dyn[Trait]`)를 만들 때만 검사하고 만든다. 시작 CPU 시간이
    `use os` + `print(1)` 12.2%, `examples/fmt.cy` 2.2%, `examples/word_count.cy` 2.0% 더 줄었다. 3단계 전(0.5.17)과
    견주면 `table_convert` 12.4%, `word_count` 11.8%, `fmt` 13.1%, `print(1)` 24.6% 줄었다.
  - 내장 · 표준 모듈 템플릿의 인스턴스도 닿을 때만 검사하고 만든다. `print(1)`이 만드는 함수가 35개에서 16개로 줄었고, 시작
    CPU 시간이 `word_count` 4.9%, `fmt` 4.2%, `table_convert` 3.1% 더 줄었다. 0.5.17과 견주면 `table_convert` 14.5%,
    `word_count` 15.5%, `fmt` 16.3%, `print(1)` 27.8% 줄었다(`docs/decisions/project_lazy_instance_bodies.md`).
    - 찾은 메서드와 한 이름의 다른 오버로드, 인스턴스 타입의 trait 구현 메서드에 그 타입 인자로는 컴파일되지 않는 본문이
      있어도, 프로그램이 닿지 않으면 오류가 아니다. `cyber check`와 LSP도 같은 판정을 한다(전에는 둘 다 오류).
    - C API: `cl_vm_set_check_instances(vm, true)`는 컴파일이 인스턴스에 만드는 메서드(찾은 이름의 오버로드, trait 구현)를
      모두 바로 검사한다(전 동작). 아무도 찾지 않는 메서드는 만들어지지 않으므로 검사되지도 않는다. `cl_mod_lazy_bodies`로
      불러오는 모듈의 시험에 쓴다.
  - 호출 자리마다 만드는 포인터 배치를, 지역 변수가 표시하는 칸을 함수마다 한 번 계산해 두고 복사해 만든다. 배치는
    포인터 칸의 목록으로 둔다. 시작 명령 수가 `table_convert` 5.2%, `fmt` 1.5%, `word_count` 1.3% 줄었다.
  - 코드가 만들어지지 않은 함수를 코드가 부르면, 엉뚱한 주소로 뛰지 않고 컴파일이 'Internal error: no code was
    generated for ...' 오류로 실패한다. 컴파일러 결함을 드러내는 검사다.

## 빌림

- 공유 빌림을 든 값을 `scope` 인자로 넘긴 호출의 결과로 관리형 값을 쓰는 것을 막는다(N-225, 0.5.16에도 있던 결함).
  `type W: p &H`, `fn pw(scope w W) -> scope &H`, `h &H`일 때 `pw(W{p: h}).xs = v`가 컴파일되고 같은 주인의 다른 빌림이
  해제된 메모리를 읽었다. 이제 'Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.'다.
  리터럴, 옵션(`?&H`), 지역 변수(`w := W{p: h}`), 값을 돌려주는 호출(`pw(mk(h))`)에 든 것 모두 같다.
  - 깨지는 변경: 인자가 그런 타입의 값을 빌린 것이면(`peek(&&p)`, `peek(&p)`, 매개변수 `q &&P`를 넘긴 `peek(q)`,
    `fn peek(scope p &&P) -> scope &Tok`, `P`에 `&T` 필드) 결과가 그 빌림인지 값 안을 가리키는지 알 수 없어 같은
    오류다. 결과를 `&&Tok`으로 돌려주면 된다. 리스트 · 벡터 · 맵의 원소(`ws[1].tag = v`)는 그대로 된다.
- `hash`를 정의하고 메모리를 소유하는 키로 맵에 제자리 연산을 하면(`m[k] += 1`, `m[k].n += 1`) 키의 사본이 하나씩
  새던 것을 고쳤다(N-181, 0.5.16에도 있던 결함). 0.5.17에서는 `str` 필드만 가진 키는 새지 않았고, `[]int`처럼 매개변수에
  빌려 줄 수 없는 필드가 있는 키가 샜다.
  - 같은 고침으로 제자리 연산의 키를 돌려주는 호출이 한 번 덜 돈다. `M[pick(&ss).*] += 1`에서 `pick`이 3번에서 2번이
    됐다. 한 번이어야 맞고, 남은 한 번은 N-236으로 등록했다.
- 함수가 빌림을 거쳐 리스트를 통째로 바꾸거나 키워서(`p.* = {}`, `p.* << v`, `self.items = {}`, `clear`, `remove`,
  `pop`) 혼자 가진 버퍼를 해제하면, 그 원소를 빌린 지역 변수 · 반복문 · 호출이 있을 때 panic한다(N-221, 0.5.16에도
  있던 결함). 전에는 `ys := xs`, `show(&ys, &&xs[1])`에서 `show`가 `t := &o.*[1][0].s` 뒤에 `p.* = {}`를 하면 `t`가
  해제된 메모리를 읽었다. 이제 'Cannot change `the elements of a list` while a local borrows `o.*[1][0].s`, ...'다.
  맵의 원소를 `if` 식으로 고른 인자(`show(if (c) &m[k][1][0] else &d, &&xs[1])`)도 같다. 다른 값이 함께 가진 버퍼는
  해제되지 않으므로 그대로 된다. 케이스를 담는 원소(`fn` payload의 `enum`)를 `clear` · `pop` · `remove`로 줄인 뒤 다시
  채워 다른 케이스가 들어가던 것도 같은 검사가 막는다.
- `scope` 호출이 인자의 옵션 · choice 안에 든 관리형 리스트의 원소를 빌려 주면(`rows ?[][]int` 필드의 `t.fst()`) 그
  원소를 표시한다(N-174, 0.5.14에도 있던 결함). 전에는 사본으로 원소를 바꿔도(`gr[0] = {}`) 막지 않아 해제된 메모리를
  읽었다. 값이 그 케이스를 들고 있을 때만 표시한다. 구조체를 다섯 겹 넘게 지난 리스트도 이제 표시한다. 벡터와 맵 안의
  리스트는 아직 표시하지 않는다(N-240).
- 빌림을 담은 리터럴을 지역 변수에 담지 않고 바로 `switch`하거나(`switch V.r(&h.xs[0]):`) 돌면
  (`for HP{s: h.xs.span()}.s |x|:`, `for [1]W{W{p: &h.xs[0]}} |w|:`) 빌린 자리와 리스트 원소를 표시한다(N-175, 0.5.14에도
  있던 결함). 전에는 본문이 다른 참조로 자리를 바꿔도(`gh.xs = {}`) 막지 않아 해제된 메모리를 읽었다. 이제 지역 변수에
  담은 리터럴처럼 'Cannot change `gh.xs` while ...'로 panic한다. 리터럴이 호출로 읽은 참조 뒤의 자리를 빌리면
  (`switch V.r(&nxt(h).xs[0]):`) 지역 변수에 담을 때처럼 컴파일 오류가 난다.
- `str` 지역 변수를 키로 맵 안 리스트의 원소를 빌리면(`t := &m[key][0][0]`) 그 원소를 표시한다(N-226, 전부터 있던
  결함). 전에는 정수 키나 문자열 리터럴 키와 달리 표시하지 않아, 사본의 쓰기(`v := m['a']; v[0] = {...}`) 뒤에 해제된
  메모리를 읽었다. 반복문(`for m[key][0] |&s|:`)과 `scope` 호출도 같다. 같은 문장에서 키를 바꾸면
  (`t, key = &m[key][0][0], 'b'`) 정수 키처럼 컴파일 오류가 난다. 분기 안의 빌림과 지역 변수가 아닌 키(`&m[k()][0][0]`,
  `&m[h.k][0][0]`)는 아직 표시하지 않는다(N-242).
- 빈 리스트를 든 값을 `scope` 호출에 넘겨 결과를 지역 변수에 둔 동안, 사용자 `hash` 키의 맵 항목을 쓰는 문장 안에서
  맵을 바꾸면(`g.m[k].xs.append(size_of_g())`) 'Cannot change `g.m` while a call or a loop up the stack borrows it'로
  panic하던 것을 고쳤다(0.5.16에도 있던 결함). 빈 표시를 맵이 항목을 찾는 중이라는 표시로 잘못 봤다.

## 새 기능

- `Future.outcome() -> Outcome[T]`는 `await`처럼 기다린 뒤 일이 어떻게 끝났는지를 값으로 준다: `.done`(결과),
  `.panicked`(panic 문구), `.cancelled`(scope가 취소). `await`는 spawn 스레드의 panic을 이어받아 함께 panic하지만,
  `outcome`은 부른 쪽이 계속 돈다. 함수가 돌려준 오류(`!T`)는 `.done`의 결과다. `Outcome`은 core의 새 타입이다.
- `NoCopy` 값을 fiber로 옮길 수 있다: `fiber serve(move conn)`, `s.start(serve, {move conn})`. 전에는 'Cannot copy
  `Conn`: the type implements `NoCopy`.'라서 `^Conn`으로 감싸야 했다.

- `net`의 UDP가 멀티캐스트를 한다: `sock.join_group(group[, iface])`, `leave_group`, 보내는 인터페이스 · hop 수 · loopback을 정하는
  `sock.set_multicast({...})`, 여러 소켓이 포트를 나누는 `net.udp_bind(host, port, {reuse_port: true})`, 주소가 그룹인지 보는
  `ip.is_multicast()`. `net.Datagram`에 `truncated`(버퍼보다 길어 잘림)와 `multicast`(그룹으로 온 것)가 생겼다.
  Linux의 UDP 소켓은 이제 자신이 가입한 그룹의 데이터그램만 받는다. 전에는 같은 컴퓨터의 다른 소켓이 가입한 그룹의 것도 받았다.
- Windows에서 fiber가 기다리는 소켓을 닫으면 `error.Unknown` 대신 다른 플랫폼처럼 `error.InvalidArgument`가 온다.
- `net.listen`과 `listen_unix`의 대기 줄이 128에서 4096으로 늘었다(시스템의 한도가 더 낮으면 그 값이다).
- `net.resolve(host, {zone: true})`는 link-local IPv6 주소의 zone을 `Datagram.host`와 같은 꼴(`fe80::1%en0`)로 남긴다.
- 새 표준 모듈 `coap`(RFC 7252): `coap.get(url, opts)!`, `coap.request(method, url, opts)!`와 소켓 하나를 다시 쓰는
  `coap.connect(url)!`. 답이 없으면 다시 보내고, 블록으로 오는 큰 응답(RFC 7959 Block2)을 모은다. `res.status`는 4.04를
  404로 준다. 암호화(`coaps`)는 없다(`docs/decisions/project_coap.md`).
- `coap.serve(sock, handler, opts)!`: CoAP 서버. 겹친 요청에 처음 답을 다시 보내고, 늦는 핸들러는 빈 ACK 뒤에 따로 답하며,
  큰 `GET` 응답을 블록으로 나눈다. `links`로 `/.well-known/core`에 답하고, 멀티캐스트 요청에는 늦춰 답한다.
- `coap.observe(url)!`은 리소스를 지켜본다(RFC 7641): `while obs.next()! |res|:`. 서버는 `coap.Notifier.new(paths)`를 `serve`의
  `notifier`에 주고 `news.changed(path)`로 알린다.
- `coap`의 요청 payload가 1024바이트를 넘으면 블록으로 나눠 보내고(RFC 7959 Block1), 서버는 `max_payload`(1 MiB)까지 모은다.
- 새 예제 `examples/sensor_gateway.cy`: CoAP 센서의 값을 관찰해 HTTP로 JSON을 낸다.
- 새 표준 모듈 `numeric`: 1 · 2차원 `float` 배열. `numeric.vector`, `numeric.matrix`, `numeric.zeros` 등으로 만들고 `a + b`,
  `a * 2`, `m[.., 1] += 10`, `m.mean({axis: 0})`처럼 배열 전체를 네이티브 코드로 계산한다. 범위 인덱스는 원본과 수를 나누는 뷰다.
  비교는 마스크를 주고(`v[v > 1]`, `m.filter_rows(m[.., 0] > 1)`), `median` · `quantile` · `std`(표본) 등의 통계와 NaN으로 적은
  결측(`drop_nan`, `skip_nan`)을 다룬다. `numeric.from_rows(rows, {cols, blank})`가 CSV의 행을 행렬로 바꾸고, `sub_row(v)` 등이 행 ·
  열마다 벡터를 적용하며, `stack_rows` · `stack_cols` · `histogram`이 있다. 행렬곱은 `matmul`, 벡터의 곱은 `dot`이다(`docs/specs/2026-12-29-nd-array-design.md`).
  원소는 `int`와 `f32`도 된다. `numeric.vector(int, xs)` · `numeric.zeros(int, n)`로 만들고 `a.to(float)`로 바꾼다. 계산은 그 타입의
  수 하나와 같은 규칙이라 `int`는 `/`가 몫이고 넘침과 0으로 나누기가 panic이다. `v.take(idx)` · `m.take_rows(idx)` ·
  `m.take_cols(idx)`는 인덱스 목록의 순서대로 고른다(`m.take_rows(m[.., 0].argsort())`는 첫 열로 정렬한 행).
- `random.weighted(weights)`(무게에 비례해 고른 인덱스)와 `random.sample(xs, k)`(서로 다른 자리의 `k`개)를 더했다. `Rng`에도 있다.
- 새 표준 모듈 `cbor`(RFC 8949): `cbor.encode(x)!`, `cbor.decode(T, data)!`, `cbor.parse(data)!`가 `json`과 같은 규칙으로
  값을 옮긴다. `[]byte`는 바이트열로 싣고, 맵의 키는 정수일 수 있다(`v[2]`, `Map[int, T]`). 태그는 번호와 값으로 준다.
  `{deterministic: true}`는 키를 정렬한다. 읽기는 엄격하다: 뒤에 남은 바이트, 겹친 키, 256단계보다 깊은 값은
  `error.Syntax`다(`docs/decisions/project_cbor.md`).
- 새 표준 모듈 `http_server`: `http_server.serve(listener, handler, opts)!`가 HTTP/1.1 요청에 답한다. 연결마다 fiber 하나를
  쓰고, 핸들러는 `fn(&Request) -> !Response` 함수나 상태를 캡처한 클로저다. 크기 · 시간 · 연결 수의 한도가 처음부터 켜져
  있고, 신호나 future로 멈추면 진행 중인 요청을 마치고 돌아온다. chunked 요청 본문, 스트리밍 응답, 라우터는 아직 없다.
- `http_server.serve_parallel(listener, handler, opts)!`은 요청마다 핸들러를 스레드에서 돌린다. 여러 코어를 쓰고, 핸들러의
  panic은 그 요청의 500으로 끝난다. 핸들러는 캡처가 없는 함수여야 한다. 동시에 도는 핸들러가 `max_requests`(256)를 넘으면
  503이다.
- `FutureResolver[void]`에 인자 없는 `complete()`가 생겼다. 전에는 `void` 값을 달라고 해서 쓸 수 없었다. `is_done()`은 이미
  끝냈는지 알려 준다(두 번째 `complete`는 panic이다).
- `net.Conn.close_write()`는 쓰는 쪽만 끝낸다(`shutdown(SHUT_WR)`). 상대는 끝까지 읽고 답할 수 있다.

## 그 밖의 고침

- 밑이 1이나 -1인 정수의 음수 거듭제곱이 0이 되던 것을 고쳤다(N-291). `1 ** -2`와 `(-1) ** -2`는 1, `(-1) ** -3`은 -1이다.
- x86_64에서 계산으로 생긴 NaN(`0.0 / 0.0`)이 `-nan`으로 찍히던 것을 고쳤다(N-290). 모든 플랫폼에서 `nan`이고,
  `-math.nan`도 `nan`으로 찍힌다.
- REPL과 `persist_main` 세션에서 `fn main()`이 든 입력이 성공한 뒤 `main` 없는 입력이 모두 'Expected `main` to be a
  function.'으로 거절되던 것을 고쳤다(N-286). 앞 입력의 `main`은 부를 수 있는 함수로 남고, 저절로 다시 돌지 않는다.
- 지역 변수가 있는 REPL과 `persist_main` 세션에서 `main`이 돌려준 값 대신 앞 입력의 변수가 결과로 나오던 것을 고쳤다(N-287).
  `y := 5` 뒤의 `fn main() -> int: return 42`가 5였고, `str`을 돌려주면 깨진 글자가 나오거나 호스트 프로세스가 죽었다.
- wasm32에서 4 GiB를 넘는 리스트를 만들면 프로세스가 죽는 대신 'OutOfMemory' panic이 난다(N-284).
- `Array.ensure_unused_cap(n)`이 `n`개의 자리를 더 만들지 않던 것을 고쳤다(N-193). `cap() + 1`만 요구해서 미리 늘리는
  효과가 없었다. 이제 `len() + n`까지 늘린다. 0 이하는 아무것도 하지 않는다.
- `time.parse_duration`이 범위 안의 19자리 `ns`(`'1000000000000000000ns'`)를 `error.Range`로 거절하던 것을
  고쳤다(N-194). 이제 어느 단위든 `87649416h`까지 읽는다. `ns`로는 21자리다.
- 타입 아래에 선언한 타입 매개변수 별칭(`type P::Two[K Any] = [2]K`)을 쓸 수 없던 것을 고쳤다(N-197). `P.Two[int]`가
  'Cannot find the symbol `Two` in `P`.'였다. 별칭이 모듈 맨 위에 선언되어 있었다. 깨지는 변경: 이제 그 타입의 멤버라
  같은 이름의 멤버(`type P::Two = int`, `fn P::Two()`, enum case)와 겹치면 오류이고, 부모 타입보다 앞에 선언하면
  매개변수 없는 별칭처럼 'Undeclared symbol `P`.'다. 별칭의 대상에서 `Self`는 그 타입이다.
- 컴파일 시간에 `?T` 필드 · 지역의 수 리터럴이 `T`가 `int`일 때만 맞던 것을 고쳤다(N-283). `type P: z ?i32`의
  `P{z: 5}`를 컴파일 시간에 만들면 'Expected type `?i32`, found `int`.'였다. 컴파일 시간 `?T` 비교(`p.z == none`,
  `p.z == 5`, `p.s == 'ab'`)도 'Unsupported ?int.' 대신 런타임처럼 된다. 런타임에서도 `var g ?f32 = 1.5`가 실패하던
  것을 고쳤다. 그래서 `fn j(a ?f32)` · `fn j(a ?float)`의 `j(1.5)`는 이제 `?f32`를 고른다(정수의 `?i32`처럼).
- 컴파일 시간에 `i16` · `r16` 값을 담은 struct · 배열(`Box[i16]{a: 1}`, `const V = [_]i16{1, -2}`)을 만들면 컴파일러가
  'panic: Unsupported: Int .int'로 죽던 것을 고쳤다(N-281). `error` · `symbol` 필드도 같은 panic이었다. `meta.log`는
  `i16` · `r8` · `r16` · `r32` · `r64` 값을 타입 이름 대신 `print`처럼 찍고, `i8`의 음수를 바르게 찍는다.
- Debug 빌드에서 `const T type = int`가 'panic: Expected resolved type type.'로 죽던 것을 고쳤다(N-280). 이제
  'A constant cannot have the type `type`. Declare a type alias: `type T = ...`.' 오류다(타입 네임스페이스면
  `type Box::T = ...`, 함수 본문이면 안내 없음). 타입 선언보다 앞선 typed const(`const A Box = ...` 뒤 `type Box:`)도
  같은 panic이었는데 이제 된다.
- 오버로드된 컴파일 시간 호출에 `EvalStr` · `EvalBuffer` 인자를 넘기면(`const C = k('ab')`) 컴파일러가
  'panic: Double free'(ReleaseSafe는 'panic: integer overflow')로 죽던 것을 고쳤다(N-276). 너무 깊은 컴파일 시간
  재귀로 멈춘 호출의 인자가 새던 것도 고쳤다.
- 오버로드 호출에서 `-x`(`int`)가 먼저 선언된 `fn h(a float)`를 고르던 것을 고쳤다(N-282). 정확 일치 단계에서
  단항 `-`가 피연산자를 매개변수 타입으로 바꿨다. 이제 `x`처럼 `fn h(a int)`가 맞는다. 메서드(`v.m(-x)`), `@init`
  (`V(-x)`), `-v.a`, `-n()`, `-(x * 2)`, `- -x`, `if` 가지의 `-x`도 같고, `k(-x32)`는 `fn k(a i32)`를 고른다.
  깨지는 변경: `x`가 모호한 자리(`fn p(a float)` · `fn p(a ?int)`)에서는 `p(-x)`, `p(-(x))`, `p(-v.a)`, `p(~x)`,
  `p(if (c) -x else 0)`도 모호하다는 오류다. 컴파일 시간 호출(`const W = w()`)도 같다. 전에는 첫 후보를 골랐다. 오버로드 밖(`var i int = -x32 * 2`)은 그대로다.
- 자기를 참조하는 템플릿 타입 별칭(`type L[K Any] = ?^L[K]`)이 컴파일러를 죽이던 것을 고쳤다(N-278). 이제
  'The type alias is used before its target is known: ...' 오류다. 별칭 대상이 만드는 타입의 필드가 그 별칭을 쓰는
  경우(`type L[K Any] = ?^Node[K]`와 `Node[K]`의 `next L[K]` 필드)도 크래시 대신 같은 오류다. 필드에는 대상 타입
  (`next ?^Node[K]`)을 쓴다(N-279).
- C API: 쓰이지 않던 `cl_vm_freez`를 없앴다(N-199). 0으로 끝나는 문자열을 돌려주는 함수가 없고, 끝의 0을 빼고
  해제해 크기가 맞지 않았다. 바이트는 `cl_vm_freeb`로 해제한다.
- Cyber로 쓴 예제 tokenizer(`src/tokenizer.cy`)가 보간의 `}` 앞 공백을 다음 토큰 앞의 공백으로 보던 것을 고쳤다(N-187).
  `'%{a } %{xs[0]}'`의 `[`가 `space_left_bracket`이었다. 컴파일러는 N-156에서 고쳤다.
- macOS에서 `os.file_info(p)!.mode`가 일반 파일 · 심볼릭 링크 · 소켓에 음수이던 것을 고쳤다(N-269). `0o100644`인 파일에서 `mode.fmt(.oct)`가
  `-77134`였다. `mode_t`를 `i16`으로 읽어 부호가 늘었다. 이제 Linux처럼 `0o100644`다.
- `test.eq_near`가 NaN을 어떤 값과도 가깝다고 보던 것을 고쳤다(N-270). 깨지는 변경: `test.eq_near(1.0, math.nan)`과
  `test.eq_near(math.nan, math.nan)`은 이제 실패한다(Python `math.isclose`와 같다). 무한대는 같은 무한대와만 가깝다.
  같은 두 값은 `epsilon`이 0이나 음수여도 통과한다.
- 스크립트가 부른 `cli.repl()`의 `.doc`과 `cli.repl_doc(...)`이 'The manual is not available here.'를 내던 것을
  고쳤다(N-271). 이제 `cyber doc`이 내는 것을 낸다. 라이브러리를 넣은 프로그램에는 매뉴얼이 없어 그대로다.
- `sink` · `scope` · `const` 파라미터의 타입이 `!`로 시작하면(`fn a(sink x !int)`) 'Expected a parameter name.'으로
  파싱되지 않던 것을 고쳤다(N-263). 수식어가 없을 때처럼 이름 뒤의 스페이스에서 이름이 끝난다. 함수 · 메서드 · 람다의
  파라미터와 함수 타입(`fn(sink !int) -> int`)이 모두 같다.
- 람다의 `sink` 파라미터가 람다의 함수 타입에서 빠지던 것을 고쳤다(N-265). `var h fn(sink ?int) -> int = fn(sink x ?int)
  => 1`이 'Expected type `fn(sink ?int) -> int`, found `fn(?int) -> int`.'로 거절되었다. 깨지는 변경이 둘 있다. 람다는
  이제 같은 꼴로 선언한 함수와 타입이 같아서, `sink` 람다를 `sink` 없는 함수 타입(`fn(int) -> int`)에 넣으면 컴파일
  오류다. 그리고 `sink` 람다에 넘긴 지역 변수는 복사되지 않고 옮겨지므로 호출 뒤에 쓸 수 없다.
- `Func[...]` 파라미터가 있는 람다를 람다 인자로 부르면(`h := fn(k Func[fn(int) -> int]) -> int: ...` 뒤
  `h(|n| n + 1)`) Debug 빌드의 컴파일러가 'Expected resolved type Func.'로 panic하고 릴리스 빌드는 그 `Func`를
  누수하던 것을 고쳤다(N-266). 같은 원인으로 람다 파라미터에서 처음 쓴 템플릿 인스턴스의 필드를 찾지 못했다
  (`fn(k Wrap[int]) => k.x`가 'Field `x` does not exist in `Wrap[int]`.').
- 페이로드가 메모리를 갖지 않는 choice(`case id int`, `case none`)의 `@deinit`과 `@copy`가 돌지 않던 것을 고쳤다(N-264).
  페이로드가 메모리를 갖는 choice도 `@copy`는 무시되고 페이로드가 그대로 복사되었다. 이제 구조체처럼 프로그램의
  `@copy`와 `@deinit`이 돈다.
- `@deinit`이나 관리 필드가 있는 임시값의 필드 · 원소에 대입하면 컴파일되고 아무 효과가 없던 것을 고쳤다(N-261):
  `mkR(1).n = 4`, `mkW().a.n = 4`, `mkC().!one.n = 3`, `mkR().v[1] = 5`, `(move w.a).n = 3`. 임시 고정 배열의 원소를
  거친 대입(`mkArr()[0].n = 4`)은 평범한 구조체여도 같았다. 이제 평범한 구조체처럼
  'Cannot assign to a field of a temporary value. Assign the value to a variable first.'(원소는 'Cannot assign to an
  element of a temporary value. ...')다.
- 페이로드 없는 enum에 `@deinit`을 선언하면 컴파일러가 'TODO: E'로 죽던 것을 고쳤다(N-262). 그런 enum과 `cunion`은
  `@deinit`도 `@copy`도 가질 수 없다(error set도 같다. 그 `@deinit`도 컴파일러를 죽였다): 'An enum without payloads cannot have a `@deinit`: its values are copied as bits and
  never destructed.' 전에는 enum의 `@copy`와 `cunion`의 `@deinit`이 컴파일되고 한 번도 돌지 않았다(깨지는 변경).
- 같은 지역에서 다른 필드를 먼저 옮긴 뒤 옮긴 필드의 부분을 읽거나 빌리면(`x := move w.a` 다음 `(move w.b).n`,
  `&(move w.b)`, 인덱스나 뒤 인자 안의 `(move w.b).n`) 'This member was moved and is no longer alive.'로 잘못 거절하던 것을
  고쳤다(N-254). 그 필드는 옮긴 뒤 온전한 값이다.
  - 안쪽 필드를 옮긴 필드를 통째로 옮기는 `move o.inner`(`move o.inner.s` 뒤)는 컴파일되고 옮긴 부분을 한 번 더
    소멸시켰다. 이제 'Cannot move a partially moved value.'다(깨지는 변경). `NoCopy` 필드가 `move` 없이 옮겨지는 경우도
    같다(`x := o.inner.a` 다음 `y := o.inner`, `f(o.inner)`). 옮긴 안쪽 필드에 다시 대입한 뒤에는 통째로 옮길 수 있다.
- 깨지는 변경: `@copy` 없이 `@deinit`만 있는 프로그램의 타입은 `NoCopy`다(N-260). 전에는 그 값이 바이트로 복사되고
  두 값이 모두 소멸되어 같은 자원을 두 번 놓았다(`z := x`, `z := x.r`, `^r`, `(move w.nc).r`, 값으로 잡는 루프
  `for xs |r|:`(N-256), 맵 리터럴(N-255)). 이제 지역 변수와 그 필드는 `move` 없이 옮겨지고, 포인터 뒤의 값처럼 옮길 수
  없는 복사는 'Cannot copy `R`: the type has a `@deinit` and no `@copy`. Move the value with `move`, or give the type a
  `@copy`.' 컴파일 오류다. 그런 필드 · 페이로드를 가진 타입도 `NoCopy`다.
  - 원소를 복사하는 리스트(`[]R`)와 맵(`Map[K, R]`)은 그 타입을 담을 수 없다: 'A slice `[]R` copies its elements, so the
    element type `R` cannot be `NoCopy`. `R` has a `@deinit` and no `@copy`: give it a `@copy`, or use `Array[R]`, which
    moves the elements.' 원소를 옮기는 `Array[R]`을 쓰거나 타입에 `@copy`를 준다.
  - core의 타입(`[]T`, `Buffer[T]`)은 선언대로 복사된다. 다른 내장 모듈의 타입도 이 규칙을 따른다: `cy.VM`을
    복사하면 VM을 두 번 해제해 segfault가 났고, 이제 옮겨진다.
- `s.spawn(f, {move conn})`이 `@deinit`이 있는 `NoCopy` 값(`net.Conn`, `os.File`, `Map`)을 받는다(N-258). 전에는 'Cannot
  copy `Conn`: the type implements `NoCopy`.'로 컴파일되지 않았다.
- spawn 스레드의 panic 문구가 0으로 나누기처럼 런타임이 정해 둔 것이어도 `await`와 `outcome`에 온다(N-259): 'Spawned
  thread panicked: Division by zero.' 전에는 'Spawned thread did not finish.'만 보였다.
- 64 KiB 이상의 panic 문구가 잘리고, 그 메모리를 틀린 길이로 해제하던 것을 고쳤다(N-267). Debug 빌드에서는 프로그램이 죽었다.
  `http_server.serve_parallel`의 핸들러가 요청 본문을 panic 문구에 넣으면 요청 하나가 서버를 끝낼 수 있었다. 이제 문구가
  길이와 상관없이 그대로 온다.
- fiber가 기다리던 소켓을 다른 fiber가 닫고 바로 새 소켓을 열면, 기다리던 `read` · `accept`가 번호가 같은 새 소켓의 데이터나
  연결을 가져가던 것을 고쳤다(N-268). `write`도 같았다. 이제 닫힌 핸들의 `error.InvalidArgument`로 끝난다.
- fiber가 spawn 스레드의 결과를 받는 동안 그 결과의 `@send`는 `suspend`나 `await`를 할 수 없다. 'Cannot await while a list
  or a map runs ..., or while `await` runs the `@send` of a result.'로 panic한다. 전에는 같은 future를 기다리던 다른 fiber가
  결과를 한 번 더 꺼내 해제된 메모리를 읽었다.
- panic한 스레드의 `net` 소켓(`Conn`, `Listener`, `UdpSocket`)이 닫히지 않던 것을 고쳤다(N-257). `spawn` 스레드가
  panic하면 상대는 EOF를 받지 못하고 시간 제한까지 기다렸고, 포트는 프로그램이 끝날 때까지 잡혀 있었다. 이제
  `os.File`처럼 닫힌다. 멈춘 스레드(`cl_vm_interrupt`)의 소켓도 닫힌다.
- 옮긴 필드를 바로 읽으면(`(move w.a).n`, `(move w.o).?.n`, `&(move w.a)`, `'%{(move w.a).n}'`) 옮긴 값이 소멸되지 않고
  새던 것을 고쳤다(N-253). 옮긴 필드는 이제 지역의 자리가 아니라 호출 결과 같은 값이다. 그 빌림을 지역에 담는
  `r := &(move w.a)`는 'Cannot borrow a temporary value.', `r := id(&(move w.a))`는 'Cannot assign to local `r` a value
  that has a shorter lifetime.' 컴파일 오류다(깨지는 변경, 전에는 컴파일되고 샜다). 관리되는 필드가 없는 구조체 필드에
  대입하는 `(move w.pl).x = 3`도 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'다.
- 호출 인자로 옮긴 구조체 필드(`move w.a`)가 뒤 인자에서 fiber가 취소되면 새던 것을 고쳤다(N-252).
  `outer(move w.a, sidx(1))`, 바깥 호출의 뒤 인자(`outer(move w.a, take(&&b[sidx(0)], v))`)도 같다. 지역 변수를 옮기는
  `move q`처럼, 필드도 호출이 받을 때까지 취소 정리가 한 번 소멸시킨다. 뒤 인자의 `f()!`가 오류로 돌아갈 때도 그 필드가
  샜고, 이제 한 번 소멸된다.
- `spawn`이 스레드를 만든 뒤 시작하기 전에 panic이나 멈춤이 오면 그 스레드가 새던 것을 고쳤다(N-125). 인자의
  `@send`가 panic할 때(소켓 복제가 핸들 한도로 실패할 때 등), 그리고 `spawn`을 되풀이하던 스레드가 프로그램 끝이나 main의
  panic으로 멈출 때다. 먼저 보낸 인자가 새 스레드 몫으로 만든 핸들(`net.Conn`, `os.File`)도 전에는 프로그램이 끝날 때까지
  열려 있었고, 이제 그 자리에서 닫힌다.
  - 인자의 `@send`는 fiber 안에서 `suspend`나 `await`를 할 수 없다. 'Cannot await while ..., or while `spawn` or `await`
    runs a `@send`.'로 panic한다(깨지는 변경). 전에는 그 자리에서 멈춘 fiber가 끝나지 않으면 스레드가 샜다. 같은 꼴의
    panic 문구 끝 'while `await` runs the `@send` of a result'는 'while `spawn` or `await` runs a `@send`'로 바뀌었다.
- main이 panic할 때, 끝난 `spawn` 스레드의 `await`하지 않은 결과가 쥔 `os.File`을 두 번 닫던 것을 고쳤다. VM을 계속 쓰는
  호스트에서는 그 사이 같은 번호를 받은 다른 파일이 닫힐 수 있었다. 이제 panic 때 결과의 `@deinit`이 돌아 한 번 닫는다.
- link-local IPv6 주소에서 받은 `net.Datagram`의 `host`에 zone이 붙는다(`fe80::1%en0`, Windows는 `fe80::1%12`). 전에는
  zone이 없어 그 주소로 답하면 `error.Unreachable`이었다. `net.resolve`는 전처럼 zone 없이 준다. fiber 안에서 zone이 있는 주소에
  보내거나 연결할 때 이름처럼 작업자 스레드로 넘기던 것도 고쳤다.
- `@copy` 없이 `@deinit`만 있는 원소를 리스트 리터럴에 넣으면(`[]R{mkR(1)}`) `@deinit`이 두 번 돌던 것을 고쳤다. 내장
  리스트(`[]T`, `Array[T]`)의 리터럴은 이제 원소를 옮긴다. `@copy`가 있는 원소도 복사가 한 번 줄었다. 프로그램이 부른
  `Slice[T].@init_sequence(span)`은 원소의 `@copy`를 돌려 복사한다. 리터럴 전용 `@lit_*` 함수는 프로그램이 부를 수
  없다('Cannot access the private symbol ...', 전에는 `xs.@lit_push_span(span)`이 해제된 메모리를 썼다)(N-251).
- 사용자 `@index_addr`를 거친 리스트 원소 대입(`b[0].xs[0] = v`)이나 루프(`for b[0].xs |e|:`)에서 그 `@index_addr` 안에
  suspend한 fiber를 `cancel()`이 false로 거절하고, Fiber가 사라질 때 'The fiber is still in progress.'로 panic하던 것을
  고쳤다(N-247). 인덱스를 계산하는 자리(`b[idx(0)].xs[1] = v`, `take(&b[idx(0)].rs, mkR(5))`)에서 취소하면 오른쪽 값이나 뒤
  인자가 새던 것도 고쳤다(N-250).
- 전역에 사용자 `scope` 호출로 쓰면(`GB[0] = 'x'`, `GL[k].append(v)`, `first(&GB).* = v`, `^Box`의 `p[0] = v`)
  suspend 없이도 'Cannot change `GB[0]` while a call or a loop up the stack borrows `GB` ...'로 panic하던 것을
  고쳤다(N-249). 문장의 쓰기 검사가 그 문장 자신의 빌림 표시에 걸렸다. 스택 위의 루프 · 호출이나 다른 fiber가
  빌린 동안의 쓰기는 여전히 panic한다.
  그런 전역 원소를 제자리에서 바꾸는 메서드(`GL[k].append(v)`)는 값을 되돌리려고 자리를 한 번 더 찾는데, 그
  `@index_addr` 안에서 suspend하면 'Cannot suspend while a call finds the place of a global again to put its value
  back.'로 panic한다(사용자 결정, 깨지는 변경). 그 사이에 fiber를 취소하면 전역 원소의 값이 사라졌다.
- 사용자 `@index_addr`가 `suspend`한 동안 fiber를 취소하면 대입할 값(`b[0] = mk(3)`, `b[0].s += 'x'`)이나 문장의 임시값이
  새던 것을 고쳤다(N-237). 취소 정리가 자리를 실제로 찾는 순간의 지역 변수로 다시 만들어진다.
- `@deinit` 없이 `@copy`만 있는 원소 타입은 리스트를 복제할 때(`clone`, `+`, 공유 버퍼에 `append`) `@copy`가 불리지 않던
  것을 고쳤다(N-246). `xs += v` · `xs << v`는 `@copy`를 두 번 부르던 것을 한 번으로, `insert` · `inserted` · `removed` ·
  `appended` · `[]T(n, v)`도 필요한 만큼만 부르게 했다.
- 리스트 · 맵이 부르는 키 · 원소의 `hash` · `==` · `@copy` · `@deinit`(`remove`, `clear`, `append`, 찾기)이 fiber
  안에서 `suspend` · `await`하면 'Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an
  element, or while `await` runs the `@send` of a result.'로 panic한다(깨지는 변경). 그 사이에 fiber를 취소하면 대입이 전역 맵을 비우거나(N-238), 값이 새거나(N-237),
  자라던 맵이 원소를 잃거나(N-245), 소멸한 원소가 리스트에 남았다. std의 대기(`time.sleep`, `os.cmd`)는 그 안에서
  스레드를 막고 기다리고, 그 안에서 새로 띄워 돌리는 fiber와 지역 변수가 사라질 때의 `@deinit`은 suspend할 수 있다.
- 함수의 템플릿 매개변수가 `%S str`, `%F float`, `%N ?int`이면 부를 때 컴파일러가 'Unsupported value hash'로
  중단되던 것을 선언의 컴파일 오류 'Unsupported compile-time parameter type `str`. ...'로 바꿨다(N-189). 맞는 다른
  오버로드가 있어도, 부르지 않아도 오류다. 다른 매개변수에 따르는 타입(`fn h(%T type, %V T)`)은 부를 때 검사한다.
  컴파일 시간 문자열은 `%S EvalStr`로 받는다.

- 오버로드 함수에 호출이 든 `if` 식을 넘기면(`pick(1, if (c) g(2) else 3)`) 첫 후보의 타입으로 'Expected type `str`,
  found `int`.'가 나던 것을 고쳤다(N-214, 0.5.16에도 있던 결함). 분기가 맞지 않는 후보는 건너뛰고 다음 후보를 본다.
  첫 분기도 인자처럼 정확 일치를 먼저 본다. `fn h(a float)`가 `fn h(a int)`보다 앞에 있어도 `h(if (c) 1 else 2)`는
  `h(1)`처럼 `int` 후보를 고르고, `'a'` 분기는 rune보다 `str` 후보를 고른다. 첫 분기가 식의 타입을 정하므로
  `h(if (c) 1.5 else 2)`는 `h(1.5)`와 같다. 컴파일 시간 호출(`const K = h(if (true) 1 else 2)`)도 같다(N-243).

- 오버로드의 리터럴 순서와 모호성 검사가 `if` 식과 괄호 안의 리터럴을 보지 않던 것을 고쳤다(N-244). `fn q(a int)` ·
  `fn q(a ?str)`에서 `q('a')`는 `?str`인데 `q(if (c) 'a' else 'b')`와 `q(('a'))`는 rune으로 `int`를 골랐다. 이제 첫
  분기의 리터럴로 고른다. 깨지는 변경: 분기가 이름 · 리터럴인 `if` 식(조건은 비교 · 호출이어도 된다), 괄호 친 리터럴, `-1` 같은 수 리터럴 식도 모호성을
  검사한다. `fn p(a float)` · `fn p(a ?int)`에서 `p(-1)`, `p((1))`, `p(if (c) 1 else 2)`는 선언 순서로 고르던 것이
  `p(1)`처럼 'The call is ambiguous: ...'다.

- 컴파일 시간 호출이 오버로드의 모호성 검사를 받지 않던 것을 고쳤다(N-272). 깨지는 변경: `fn p(a float)` ·
  `fn p(a ?int)`에서 `const E = p(1)`은 리터럴 순서로 `?int`를 고르던 것이 런타임 `p(1)`처럼 'The call is ambiguous:
  ...'다. 컴파일 시간에 인자(`'x'`, 상수 `S`)를 둘 다 받는 `fn g(a ??str)` · `fn g(a ?str)`도 `??str`가 먼저 선언되면
  모호하다(전에는 먼저 선언된 것을 골랐다). 호출이 든 `if` 식 인자는 검사하지 않는다. top-level `const`에서 정확히
  맞는 후보 뒤에 선언되고 아직 쓰이지 않은 후보는 검사하지 않는다. 그 매개변수가 그 상수를 쓸 수 있기 때문이다
  (`const N = f('x')`와 `fn f(a ?[N]int)`).
- 컴파일 시간 오버로드 호출이 호출 인자를 후보마다 다시 평가해 그 부작용이 여러 번 일어나던 것을 고쳤다(N-274).
  `fn h(a float)` · `fn h(a int)`에 `h(bump(&&n))`을 넘기면 `bump`가 두 번 돌았다. 이제 호출 인자(괄호로 감싼 것
  포함)는 템플릿이 아닌 첫 후보가 한 번 평가하고, 다른 후보는 그 값을 매개변수에 맞춘다(수 변환, option 감싸기).
  그래서 호출 인자도 모호성 검사를 받는다. 깨지는 변경: `fn g(a ??str)` · `fn g(a ?str)` 순서에서 `str`을 돌려주는
  `ab()`로 `const C = g(ab())`를 쓰면 전에는 `?str` 후보를 골랐지만 이제 모호하다. 인자의 step은 그 값을 평가한
  후보가 맞지 않아도 한 번 센다. `Code` 매개변수는 전처럼 식을 평가하지 않고 받는다. 템플릿 후보와, 더
  큰 인자 안의 호출(`h(bump(&&n) + 0)`)은 아직 후보마다 평가한다(N-275).

- 제자리 연산의 키가 함수를 부르는 자리면(`M[pick(&ss).*] += 1`, `M[ss[f()]] -= 1`, `xs[get(&ps).n] *= 3`) 그 함수를 두 번
  부르던 것을 고쳤다(N-236, 전부터 있던 결함). 이제 키를 한 번 계산해 복사해 두고, 읽기와 쓰기가 같은 키를 쓴다.
  오른쪽이 키를 읽은 곳을 바꿔도(`m[pick(&ss).*] += grow(&&ss)`) 키는 바뀌지 않는다.

- 자체 resolver가 없는 C 호스트에서 4,096바이트를 넘는 `use` 경로를 만나면 기본 resolver가 스택 버퍼 밖에 쓰던 것을
  고쳤다(N-191, 0.5.15에도 있던 결함). 이제 'Failed to resolve the module ...' 컴파일 오류다. 호스트의 resolver가
  버퍼보다 긴 길이를 돌려주면 'The resolved URI of the module ... does not fit in the buffer of the resolver.' 오류다.
- `math.mul32`와 `math.clz32`가 32비트 범위 밖의 값에서 프로세스를 끝내던 것을 고쳤다(N-192). JavaScript의
  `Math.imul` · `Math.clz32`처럼 2^32로 나눈 나머지를 쓰고, NaN과 무한대는 0으로 본다(`math.mul32(4294967295, 5)`는
  `-5`).
