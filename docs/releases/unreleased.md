# 0.5.8 이후 변경 (미릴리스)

0.5.8(2026-12-04) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 파일 다루기(karan Files 범주)

karan Files 범주의 예제 초안이 드러낸 `os`의 빈 곳. 결정 `docs/decisions/project_os_files.md`.

- 더함: `os.rename(src, dst)`. 파일이나 디렉터리의 이름을 바꾸거나 옮기고, `dst`의 파일을 바꿔 넣는다. 파일시스템을
  건너면 `error.CrossesDevices`.
- 고침: `os.copy_file`이 Linux에서 'copy_file not supported on this platform'으로 panic했다. 이제 macOS · Windows 밖에서는
  읽고 쓰기로 복사한다. 내용만 복사하고 권한 · 시각은 복사하지 않는다(문서에 적음).
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): `os.copy_file(p, p)`(같은 파일을 가리키는 두 경로, 링크 포함)가 원본을 비우고
  성공했다. 이제 `error.InvalidArgument`이고 파일은 그대로다. 디렉터리를 복사하면 빈 파일을 만들거나 대상을 비웠는데, 이제
  대상을 건드리기 전에 `error.IsADirectory`다(Windows 밖).
- 고침: `File.write_all`이 쓰기마다 남은 바이트를 새 목록에 한 바이트씩 옮겼다. 이제 그대로 쓰고, `error.Interrupted`는
  다시 쓴다.
- 고침(F-258): aarch64 · arm Linux에서 `os.open_dir` · `Dir.walk`가 `O_DIRECTORY` 대신 `O_DIRECT`(x86_64 값)로 열었다. 이제
  아키텍처로 갈린다. arm64 Linux 컨테이너에서 `modules/os.cy`로 확인했다.
- 더함: `os.read_dir(path) -> Error![]DirEntry`. 디렉터리 하나의 항목을 이름(바이트) 순으로 돌려준다(Go `os.ReadDir`).
  `for os.read_dir(p)! |e|:`로 돈다. 전에는 `iter := dir.iterator()` 뒤 `while iter.next(&dir)! |e|:`뿐이었다.
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것, Windows): `os.open_dir`이 파일 경로도 열었고, `FindFirstFileW` · `CreateFileW`의
  실패(`INVALID_HANDLE_VALUE`, -1)를 `none`과 비교해 놓쳤다. 첫 항목이 쓰레기였고 `create_file`의 실패가 성공이 되었다. 이제
  파일 경로의 `open_dir`은 `error.NotADirectory`이고 실패는 그 오류로 돌아온다. Windows에서 실행으로는 확인하지 못했다(CI).
- 더함: `os.OpenMode.append`(없으면 만들고, 쓰기마다 파일 끝에 붙인다, `O_APPEND` · Windows `FILE_APPEND_DATA`)와
  `os.append_file(path, text)` · `os.append_file_bytes(path, bytes)`. 전에는 `create_file(p, false)` 뒤 `seek_from_end(0)`이라
  여러 프로세스가 쓰면 서로 덮었다. `OpenMode`에 갈래가 늘어 그 위의 빠짐없는 `switch`는 `.append`를 더해야 한다.
- 더함: `os.create_dir_all(path)`(중간 디렉터리까지 만들고, 이미 있으면 성공)와 `os.remove_dir_all(path)`(하위까지 지우고, 링크는
  따라가지 않는다. 경로가 링크면 링크만 지운다. 파일이면 `error.NotADirectory`).
- 더함: `os.temp_dir()`(`TMPDIR` 또는 `/tmp`, Windows는 `TMP` · `TEMP` · `USERPROFILE` · `SystemRoot`), `os.make_temp_dir(prefix)`(그 안에
  새 디렉터리, POSIX `mkdtemp`, 모드 0700), `os.set_file_mtime(path, sec, nsec)`(수정 시각만 바꾸고 접근 시각은 둔다,
  `utimensat` · Windows `SetFileTime`).

예제(karan Files 범주): `examples/copy_tree.cy`(`rsync -rt`처럼 바뀐 파일만 복사하고 수정 시각을 옮긴다, `-delete` · `-dry`, 서로 안에 든
두 트리는 거부).
`examples/bulk_rename.cy`(regex와 템플릿으로 이름을 한꺼번에 바꾼다, `#` 번호, 계획을 먼저 보이고 이름이 겹치는 계획은
거부, `rename_new`로 두 단계를 거쳐 비워지는 이름을 받고 실패하면 모두 되돌린다).
`examples/dup_finder.cy`(내용이 같은 파일 찾기, 크기로 먼저 묶고 `Wyhash`를 조각씩 갱신해 해시한 뒤 바이트로 확인,
하드 링크는 한 번만 센다). docs.md에 `Wyhash`(한 번에 · 조각씩) 설명을 더했다.

예제(karan Networking 범주): `examples/whois.cy`(도메인 · IP · AS 번호를 IANA에 묻고 `refer:` · `whois:` ·
`Registrar WHOIS Server:` · `ReferralServer:`를 따라 다음 서버로, `host:port`도 읽는다. 답은 오는 대로 보이고 referral이
실패하면 알리고 멈춘다. 인자가 없으면 스레드 위의 가짜 서버 둘을 상대로 돈다). docs.md TCP 절에 옵션을 도는
`while next |server|:` 고리를 더했다.
`examples/port_scanner.cy`(`nmap -sT`처럼 포트 목록 · 범위를 스레드 여럿에 나눠 연결해 보고 열림 · 닫힘 · 응답 없음 ·
실패로 가른다, 먼저 말하는 서버의 첫 줄을 정제해 보이고 잘 알려진 서비스 이름을 붙인다, 기본은 IPv4이고 `-6`). docs.md TCP
절에 일을 나눠 `spawn`하고 레코드 목록을 모으는 꼴을 더했다.

## 빈 조각 · 빈 span

- 고침(F-264, Files 예제 탐침에서 찾음): 빈 슬라이스의 span을 네이티브 함수에 넘기면 호스트가 중단되었다
  ('cast causes pointer to be null', `Wyhash.hash(0, []byte{}.span())`). 이제 빈 조각으로 받는다.
- 고침(F-265): `[N]T`의 끝 빈 조각 `v[N..N]` · `v[N..]`이 'Out of bounds index: N' panic이었다. 그 때문에 `Wyhash.update`가
  48바이트 버퍼를 꼭 채우는 조각에서 panic했다. 같은 꼴의 `[0]T ** n` · `v ** 0` · `[0]T.as_ptr_span()`도 고쳤다(Fable 리뷰).

## 덮어쓰지 않는 이름 바꾸기

- 더함: `os.rename_new(src, dst)`. 대상에 무엇이 있으면 `error.AlreadyExists`로 아무것도 바꾸지 않는다(macOS `renamex_np`
  `RENAME_EXCL`, Linux `renameat2` `RENAME_NOREPLACE`, Windows `MoveFileExW` 플래그 없이). 확인과 이름 바꾸기가 한
  단계라 대소문자만 다른 이름(macOS) 같은 것도 덮지 않는다. `bulk_rename` 예제 리뷰가 `rename`으로 파일이 사라지는 경로를
  재현해 더했다(사용자 결정 "os.rename_new").
- 고침: `os.parse_args`가 빈 인자(`''`)에서 'OutOfBounds' panic이었다. 이제 옵션이 아닌 인자로 `rest`에 간다.
- 고침(F-266, Files 예제 작성 중 찾음): NUL 바이트가 든 바늘의 `str.index` · `contains`가 문자열 끝 너머를 맞혔다
  (`'holiday-001.jpg'.contains('\x00')`가 `true`). SIMD 검색의 마지막 조각이 끝 너머를 0으로 채워 읽고 비교했다.
- 바뀜: `str.split(sep)`이 끝의 빈 조각도 남긴다. `'a,'.split(',')`가 `{'a'}`에서 `{'a', ''}`가 된다(앞 · 가운데 빈 조각은
  이미 남겼고, `regex`의 `split`과 Python · Go도 그렇다). 줄 단위로 읽으며 빈 줄을 건너뛰는 코드는 그대로 동작한다.
- 더해짐: `os.FileInfo.device`(파일이 있는 장치, Windows는 볼륨 일련번호). `inode`는 한 장치 안에서만 유일하니 같은 파일인지는
  `(device, inode)`로 가린다. Windows `file_info`가 이제 `inode`(파일 번호)도 채우고, 링크를 따라간다(전에는 `inode`가 0이고 링크 자체의 속성). Linux는 statx로 `stat`의 모든 필드를 요청한다(NFS · FUSE에서 크기가 낡을 수 있던 것). `FileInfo`를 필드 이름으로
  만들던 코드는 `device`를 더해야 한다.
- 바뀜: `f() !else |err|: block`이 문장일 때(`f`가 `!void`) 블록이 끝에 닿아도 된다. 블록 뒤에서 이어 간다(`try:` 한 줄과
  `else |err|:`와 같다. 다만 호출 인자 안의 `!`는 블록이 아니라 전처럼 함수 밖이나 둘러싼 `try`로 가고, 호출의 임시 값은 블록이
  끝난 뒤에 소멸한다). 전에는 'An `!else` block must not reach its end.'라 `try:`로 바꿔야 했다. 값을 내는 식
  (`n := f() !else |err|: ...`)은 그대로 블록이 끝나야 한다(Files 예제의 마찰, 사용자 결정 2026-12-04).
- 더해짐(`os`): `link_info(path)`(링크를 따라가지 않는 `file_info`, POSIX `lstat`), `read_link(path)`, `symlink(target, path)`
  (`ln -s`, Windows는 대상이 디렉터리인지 보고 디렉터리 링크로, Developer Mode나 권한이 없으면 `PermissionDenied`),
  `set_file_mode(path, mode)`(`chmod`, Windows는 Go처럼 읽기 전용만). Windows `FileInfo.mode`가 이제 `0o444` · `0o666`
  (디렉터리는 `0o111` 더함, 전에는 0). 고침: Windows `copy_file`로 같은 파일을 복사하면 `InvalidArgument`(전에는
  `PermissionDenied`). Windows `remove_file` · `remove_dir`(그래서 `remove_dir_all`도)이 읽기 전용 파일을 지운다(Go
  `os.Remove`처럼 속성을 풀고 다시 시도, 전에는 `PermissionDenied`). 이 판부터 Windows PC에서 `os_files` 테스트를 돌려
  확인했다.
- 더해짐: `os.Walker.skip()`(마지막 항목 아래를 건너뜀: 디렉터리면 그 안, 파일이면 그 디렉터리의 나머지, walkdir
  `skip_current_dir` · Go `fs.SkipDir`). `copy_tree`가 접두 검사 대신 쓴다.
- 더해짐: core `Set[T]`(`add` · `contains` · `remove` · `try_remove` · `size` · `clear` · `to_slice` · `for` · `==`,
  `print`은 `{1, 2}`). 값은 `Map`의 키로 두므로 키가 되는 타입을 받는다. `copy_tree` · `bulk_rename` · `dup_finder`가
  `Map[T, bool]` 대신 쓴다.
- 빨라짐: `Wyhash.update`가 48바이트 블록 라운드를 Zig에서 돌린다(`Wyhash.hash`처럼). 10 MiB를 64 KiB씩 넣을 때
  ReleaseFast에서 252 ms → 3 ms. `update`를 조각 크기별로 `hash`와 대조하는 테스트를 더했다.
- 더해짐: 모듈 `net`(TCP). `net.connect(host, port, {timeout})` → `Conn`(`read` · `read_all` · `write` · `set_timeout` ·
  `close`), `net.listen(host, port)` → `Listener`(`accept` · `port`, 포트 0은 빈 포트), `net.resolve(host)`. POSIX는
  libc, Windows는 `ws2_32`. `os.Error`에 `ConnectionReset` · `AddressInUse` · `Unreachable` · `HostNotFound`가 더해졌다.
  wasm은 지원하지 않는다.
- 고침: `@send`를 가진 `NoCopy` 값을 `spawn`에 넘길 수 없었다(`@call`이 인자 튜플을 빌려 복사하려 해 'Cannot copy').
  이제 `spawn f(move x)`가 값을 옮기고, 원본은 보낸 뒤 소멸된다. `net.Conn` · `Listener`는 이것으로 소켓을 복제해 보낸다.
- 고침: `spawn` 둘을 잇달아 하면, 첫 작업이 아직 대기열에 있는 동안 두 번째 작업이 새 작업자를 얻지 못했다. 쉬는 작업자를
  두 작업이 함께 기다려, 메인 스레드가 `await` 없이 소켓을 기다리면 두 번째 작업이 영영 돌지 않았다(Windows · Linux에서
  `whois.cy` 데모가 멈춤). 이제 대기 중인 작업 수까지 세어 작업자를 더 띄운다.
  작업자 수는 CPU 수보다 하나 적되 최소 2개다.
- 고침: `spawn`에 ASCII가 아닌 문자열(`'é'`, `'\xb5'`)을 넘기면 panic('Retaining untracked heap object')했다.
- 더해짐: `spawn`이 슬라이스 `[]T`(원소를 보낼 수 있으면)와 레코드(`@send`도 `@deinit`도 없고 `NoCopy`가 아니며 필드를 모두
  보낼 수 있는 구조체)를 인자와 결과로 주고받는다. 전에는 'Expected sendable: []int'라 구조체마다 `@send`를 써야 했다.
  보낼 수 없는 타입의 오류 문구가 무엇을 보낼 수 있고 어떻게 고치는지 말한다.
- 더해짐: 모듈 `http`. `http.get(url, {timeout, headers, redirects})` · `http.request(method, url, {body, ...})` →
  `Response`(`status` · `reason` · `headers`(소문자 이름) · `body` []byte, `text()` · `header(name)` · `ok()`). 4xx · 5xx는
  오류가 아니다. 오류는 `os.Error`와 `HttpError`(`InvalidUrl` · `TooManyRedirects` · `TlsFailed` · `BadResponse`).
  `timeout`은 요청 전체(Go `Client.Timeout`). Zig `std.http.Client`(TLS)를 `http` 전용 `Io.Threaded`에서 돌리고, 시간이 다
  되면 그 작업을 취소한다.
  리다이렉트는 직접 따라가, `Authorization` · `Proxy-Authorization` · `Cookie`는 첫 URL의 스킴 · 호스트 · 포트에만
  보낸다. 303과 `POST`의 301 · 302는 `GET`으로. 공백이나 제어 문자가 든 URL · `Location`은 거부한다.
- 더해짐: `net.Listener.set_timeout(d)`(`accept`가 그 시간까지 기다리고 `error.TimedOut`, Go `SetDeadline`),
  `net.split_host_port(s)` · `split_host_port(s, default_port)` · `join_host_port(host, port)`와 `net.HostPort`(Go
  `SplitHostPort` · `JoinHostPort`, IPv6는 `[::1]:80`. 기본 포트가 있으면 포트를 빼도 되고 맨 IPv6 주소도 받는다).
- 고침: 상수를 옵션 자리에 쓰면(`{timeout=Timeout}`, `var d ?Duration = Timeout`) 'Unsupported expansion of
  compile-time value of type: `?Duration`.' 컴파일 오류였다.
- 없어짐(깨지는 변경): `os.fetch_url`. `http.get(url)!.text()`를 쓴다. 이 함수는 본문을 버려 늘 빈 문자열을 돌려주었다.
- 더해짐: `spawn`한 스레드가 `net` 소켓 · `http` 요청 · `time.sleep`에서 기다리는 동안은 CPU 몫에 세지 않는다. 대기열에
  작업이 있으면 작업자를 더 띄운다(CPU 수보다 최대 256개 더, Go가 시스템 콜 중인 goroutine에 스레드를 더 주듯). 전에는
  네트워크를 기다리는 작업도 CPU 수 - 1개까지만 동시에 돌아, `port_scanner.cy -workers=64`가 10코어에서 9개씩만 돌았다.
  `#[extern]` C 함수는 `c.blocking_begin()` · `c.blocking_end()`로 감싸 같은 대접을 받는다.
- 빨라짐: `rows[i] += x`(원소 · 필드 · 맵 값의 `op=`)가 그 타입의 `+=` 메서드를 불러 제자리에 덧붙인다. 전에는 원소를 읽어
  새 슬라이스를 만들고 되써서 덧붙일 때마다 복사했다(1만 번에 0.97 s → 4 ms 꼴).
- 더해짐: `str.from_utf8_lossy(bytes)`(UTF-8이 아닌 바이트마다 U+FFFD, `runes`처럼. Rust는 잘린 시퀀스에 하나)와 `s.escape()`(제어 문자를
  `\n` · `\e` · `\x01` · `\u{9b}`처럼, UTF-8이 아닌 바이트는 `\x??`, 역슬래시는 `\\`). 밖에서 온 글을 터미널에 낼 때 쓴다.
- 더해짐: `net.Conn`이 `io.Reader`라 `io.Scanner(&conn).next_line()`으로 한 줄씩 읽는다. `Scanner.next_line(limit)` ·
  `next(next_fn, limit)`은 `limit` 바이트에서 자르고 나머지는 다음 조각으로(Python `readline(limit)`). 읽기가 조각 중간에서
  실패하면(시간 초과) 받은 부분을 먼저 돌려주고 오류는 다음 호출에서(Go `bufio`). 전에는 받은 부분을 버렸다.
- 고침: `io.Scanner`를 `os.File`에 쓰면 `error.EndOfFile`이 `os.Error`에 없다는 컴파일 오류였다. 이제 끝은 `read`가 0을
  돌려주는 것 하나다. `io.StrReader.read`도 끝에서 오류 대신 0을 돌려준다(깨지는 변경).
- 더해짐: `net.resolve(host, {family=.ipv4})`와 `net.Family`. 그 판의 주소가 없으면 `error.HostNotFound`.
- 고침: URL import(`use m 'https://...'`)가 본문을 버려 빈 모듈을 읽었다(오류 없이). 이제 받은 소스를 읽는다.

## 컴파일 타임 평가(발표 예제 검증에서 찾음)

docs.md의 메타프로그래밍 예제를 그대로 실행해 보다 드러난 것. 테스트 `meta/type_info_struct_top_level.cy` ·
`meta/ct_call_depth.cy` · `meta/ct_call_depth_error.cy` · `meta/type_const_template_init.cy` ·
`meta/type_const_self_error.cy`.

- 고침(F-267): 파일 맨 위의 `#info := type.info(Point).!struct`가 컴파일러를 세그폴트로 죽였다. 그 자리에서는 struct의
  필드가 아직 해석되지 않았다. 이제 `type.info`가 대상 타입을 먼저 해석한다.
- 고침(F-268): 컴파일 타임 함수 호출이 템플릿 확장의 깊이 제한(20)을 같이 써서 `const F = fib(25)`가 'Maximum resolve
  depth reached.'였다(docs.md의 `fib(30)` 예제도). 이제 호출은 따로 센다. 호출마다 컴파일러의 스택에서 본문을 평가하므로
  깊이는 100단계까지, 그리고 맨 바깥 호출부터 스택을 4 MiB 넘게 쓰면 거기서 멈춘다. 본문이 큰 식이면 한 단계가 수백 KiB를
  써서(디버그 빌드) 전에는 한도 안에서도 컴파일러가 세그폴트로 죽을 수 있었다. 둘 다 'Inline eval: The calls are nested too
  deep. The limit is 100 calls, and fewer when the bodies are large.'
- 고침(F-269): 컴파일 타임의 `'field' + str(i)`(`EvalStr`과 `str`)가 'Can not apply `+` to `EvalStr` and `str`.'였다. 이제
  `EvalStr`로 잇는다. `str` 둘(`fn twice(s str) -> str: return s + s`의 `const T = twice('ab')`)은 'Inline eval: Unsupported
  function: `hostFunc`'였다. 이제 `str`로 잇는다. `type X[T] const:` 템플릿의 `X[Foo]{...}` 초기화가 'Unsupported: type_const'였다(`var v X[Foo] = {...}`는
  되었다). 이제 본문이 돌려준 타입으로 초기화한다.
- 고침(F-270): `type S const:` 본문 안에서 `S`를 쓰면(`type.info(S)`, `var x S = 1`, 필드 타입 `?^S`) 아직 정해지지 않은
  타입을 읽어 컴파일러가 'panic: incorrect alignment'로 죽었다. 타입은 본문이 돌려준 것이라 본문이 그 이름을 쓸 수 없다. 이제
  쓴 자리에서 'The type `S` can not be used before its `const` body returns it.' 오류. 테스트
  `meta/type_const_self_error.cy`.
- 고침(F-271): 컴파일 타임 함수 호출이 호출마다 매개변수 표와 지역 목록을 새로 할당했다. 디버그 빌드의 할당기는 할당과 해제마다
  스택 트레이스를 기록해서 `const F = fib(25)`가 51초 걸렸다. 이제 돌아온 호출의 저장소를 다음 호출이 재사용해 2.6초.
  ReleaseSafe는 원래 호출 하나에 1µs 아래였고(`fib(30)` 약 1초) 그대로다.
- 정책(F-272): `type X const:`의 이름은 본문이 돌려준 타입을 가리킨다(type alias와 같음). 전에는 런타임의 `Al.make()`만
  되고 컴파일 타임의 `const C = Al.seven()`, `#if`, 컴파일 타임 함수 안의 접근은 'Can not find the symbol `seven` in `Al`'이었고
  `meta.has_decl(Al, 'seven')`은 false였다. 이제 모두 돌려준 타입의 멤버다. `Box[Foo].seven()` 같은 템플릿 인스턴스도 같다.
- 정책(F-272): const 이름으로 선언한 메서드(`fn (&Gen) m()`, `fn Gen :: f()`)는 전에는 오류 없이 어디서도 보이지 않는 곳에
  들어갔다. 이제 본문이 만든 타입(`meta.new_struct`)이면 그 타입의 메서드가 된다. 기존 타입을 돌려주면 '`is_abs` can not be
  declared for `Path`: the `const` body returns the existing type `UnixPath`. Declare it for `UnixPath`.' 오류(시스템마다 다른
  타입이 되는 `type Path const:`에 붙이면 한쪽 시스템에서만 컴파일되기 때문). `type X[T] const:` 템플릿에 선언하면 '... a method
  can not be declared for a `type X[...] const:` template yet.' 오류. 생성 타입에 `@deinit` · `@copy` · `@clone` · `@send`를
  선언하면 오류(본문이 타입을 완성한 뒤에 메서드가 옮겨지므로, 전에는 조용히 무시되었다). `Al(3)`처럼 const 이름으로 `@init`을
  부르는 것도 된다(전에는 'Unsupported call from symbol: `type_const`'). 테스트 `meta/type_const_members.cy` ·
  `meta/type_const_member_error.cy` · `meta/type_const_template_member_error.cy`.
- 고침: 컴파일 타임에 상수 배열을 인덱싱하면(`const Names = [_]str{...}`의 `Names[i]`) 'Unsupported auto cast.'였다. `str`
  값을 `EvalStr` 자리(`meta.StructField`의 `name`)에 넣으면 'Expected type `EvalStr`. Found `str`.'였다. 같은 폭 정수의
  `as[r64]`도 컴파일 타임에 된다.
- 문서: Reflection · `#for` · Inline type creation 예제가 없어진 `fields.length`를 썼다(`fields.len()`). 파일 맨 위 `#for`의
  본문에는 실행문을 둘 수 없어서, `print`를 끼우는 `#for` 예제를 함수 안으로 옮겼다.

## `^T` 순환 탐지

docs.md가 약속한 순환 탐지가 없었다(F-43). 결정 `docs/decisions/project_ref_cycles.md`.

- 고침: `^T` 순환이 남은 프로그램이 디버그 빌드에서는 'unreleased refcount'만 찍고, 릴리스 빌드에서는 아무 말 없이 종료 코드
  0으로 끝났다. 순환에 낀 객체의 `@deinit`은 실행되지 않았다. 이제 main 블록의 지역과 전역을 정리한 뒤 힙에 객체가 남아 있으면
  eval이 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. ...'로 끝나고, CLI의
  종료 코드는 1이다. 실행 중에는 비용이 없고, 끝에서 힙을 한 번 센다.
- spawn 스레드는 결과를 destruct한 뒤 검사한다. 그 future의 `await`가 'Spawned thread panicked: Reference cycle: ... after the
  thread ended: ...'로 panic한다. await하지 않은 future의 순환은 보고 없이 정리된다.
- 검사하지 않는 경우: `persist_main`, `single_run`, 관리되는 값을 돌려주는 `fn main() -> T`, 시작할 때 힙이 비어 있지 않던
  eval(앞선 persist eval의 지역, 호스트가 만든 값), eval 중에 `cl_thread_retain`을 부른 호스트.
  tars-agent 세션 VM(`persist_main`)의 동작은 바뀌지 않는다.
- C API: `cl_thread_check_memory`가 이제 남은 객체 수를 돌려준다(전에는 늘 0). `cl_thread_count_objects`가 각 힙 페이지의
  첫 칸을 세지 않던 것을 고쳤다.
- 테스트 `memory/ref_cycle_panic.cy` · `concurrency/ref_cycle_spawn_panic.cy`.
