# std `log` 모듈

2027-01-02. 계획 4.10(`docs/specs/2026-12-31-std-node-bun-plan.md`). 스크립트 · cron 작업 · 서버가 쓰는 단계별 ·
구조화 로그.

## 비교

| | 단계 | 필드 | 형식 | 설정 | 출력 · 동시성 |
| --- | --- | --- | --- | --- | --- |
| Python `logging` | DEBUG–CRITICAL(숫자) | `extra=`, `%` 포맷 인자 | `Formatter` 문자열, JSON 없음 | `basicConfig` · 이름 붙은 logger 계층 · 핸들러 | 핸들러마다 잠금 |
| Go `log/slog` | Debug · Info · Warn · Error(정수, 사이 값 허용) | `Info(msg, "k", v, ...)` 짝, `slog.Int` 등 Attr, `With` · `WithGroup` | `TextHandler`(logfmt) · `JSONHandler` | `SetDefault`, `HandlerOptions.Level`(`LevelVar`로 바꿈) | 핸들러가 한 번에 한 줄 쓰기 |
| Rust `log` · `tracing` | trace–error, 컴파일 시점 상한 | `info!(k = v; "msg")`, tracing은 span | 구현체(`env_logger` · `tracing-subscriber`)가 정함, JSON은 선택 | `RUST_LOG` 환경 변수를 구현체가 명시 초기화에서 읽음 | 구현체 |
| Zig `std.log` | err · warn · info · debug, 컴파일 시점 | 포맷 인자만, scope | `std_options.logFn`으로 바꿈 | 컴파일 시점 `log_level` | 기본 stderr 잠금 |
| Nim `std/logging` | lvlAll–lvlNone | 없음(문자열) | `fmtStr` 치환 | `addHandler`, 전역 · 스레드별 | 핸들러 |
| Node `console` · pino | console은 단계 없음 · pino trace–fatal | pino `info({k: v}, msg)`, `child` | pino는 JSON Lines, 사람용은 `pino-pretty` 파이프 | 생성자 옵션, `LOG_LEVEL`은 관례일 뿐 | pino는 비동기 쓰기 |
| Bun | console뿐 | 없음 | 없음 | 없음 | 없음 |

## 결정

1. 이름은 `log`(Rust · Zig · Go와 같다). `use log`는 그 파일에서 core의 `log(x)`(호스트로 보내는 함수, 임베딩용)를
   가린다. core `log`는 스크립트에서 거의 쓰지 않으므로 받아들인다.
2. 부르기는 Go `slog`의 짝 꼴이다: `log.info('served', 'path', p, 'ms', ms)`. 키는 `str`, 값은 어떤 타입이든(`%T`).
   Cyber에는 가변 인자가 없어서 짝 0–6개 오버로드를 둔다. 짝이 홀수면 맞는 오버로드가 없어 컴파일 오류다(slog는 실행
   시점에 `!BADKEY`). 레코드 리터럴(`@init_record`)은 값 타입이 하나뿐이라 `{port: .int(8080)}`처럼 길어져 택하지 않았다.
3. 단계는 `debug < info < warn < error` 넷(slog와 같다). trace · fatal은 없다: 스크립트는 `error` 뒤 `os.exit`를 쓴다.
   기본은 `info`. 단계를 넘지 못한 줄은 값을 글로 바꾸기 전에 버린다(인자는 계산된다: 매크로가 없다). 비싼 값은
   `log.enabled(.debug)`로 감싼다.
4. 형식 둘. `text`(기본)는 `2027-01-02T08:06:50.378Z INFO  served path=/x ms=12`로 사람이 읽는다. 단계 이름은 stderr가
   터미널일 때 색을 입힌다(`term.style`, `NO_COLOR`를 따른다). `json`은 한 줄 한 객체(JSON Lines)로
   `{"time":"...","level":"info","msg":"served","path":"/x","ms":12}`. 시각은 UTC RFC 3339에 밀리초. `time: false`로
   뺀다(journald처럼 시각을 붙이는 곳, 시험).
5. 값: `str` · 수 · `bool` · 오류(`error.NotFound`)는 그대로. `Display`를 구현한 타입(`Time` · `Duration` 등)은
   `text()`. 열거형은 case 이름, 옵션은 값 또는 `none`(JSON `null`). 그 밖의 구조체 · 목록 · 맵 · choice는 `json`에서
   객체 · 배열(공개 필드, `Map` 키는 정렬)이고 `text`에서는 `to_print_string`. 함수 · 포인터 · 트레이트 객체는
   `to_print_string`의 글이다. `json.from`을 쓰지 않고 `log.cy`가 타입을 직접 훑는다(리뷰: span · 함수 필드 · `&&x`가
   컴파일되지 않았고, `&Duration` · 고정 배열 · 중첩된 무한대가 형식마다 달랐다). `byte` · `r64` 같은 raw 정수는 두 형식
   모두 10진수다(리뷰 High: `byte(10)`이 날 개행으로 나갔다). `^T` · `&x` · `&&x`는 가리키는 값이다.
6. 주입 막기: `text`에서 메시지 · 키 · 값의 C0 · DEL · C1 제어 문자, U+2028 · U+2029, 백슬래시, UTF-8이 아닌 바이트는
   `\n` · `\x1b` · `\u0085` · `\u2028` · `\\` · `\xff`로 바꾸어, 입력이 가짜 줄을 만들거나 터미널을 조작하지 못하게 한다.
   공백 · `=` · `"` · 백슬래시가 든 값이나 빈 값은 따옴표를 친다(logfmt). 한글처럼 ASCII 밖 글자만 있으면 그대로다. 메시지는
   따옴표를 치지 않으므로 입력으로 만든 메시지가 필드처럼 보일 수 있다: 프로그램은 `json`을 읽는다(문서에 적음). `json`은
   JSON 이스케이프가 막고, UTF-8이 아닌 바이트는 U+FFFD가 되어 줄이 늘 유효한 JSON이다.
7. 설정은 명시적이다: `log.setup(Options{level, format, time, out, file})`. 빠진 설정은 기본값으로 돌아간다(문서에 예를
   적음). 실패는 모듈 자신의 `log.Error`다. 환경 변수를 저절로 읽지 않는다(`.env` 결정과
   같다, `project_dotenv.md`). `log.parse_level(os.get_env('LOG_LEVEL') ?else 'info')`처럼 읽는다. `set_level` · `level()` ·
   `enabled(level)`도 둔다.
8. 출력은 stderr(기본) · stdout · 파일(`file`, 이어 쓰기, 없으면 0644로 만듦). 회전은 없다(logrotate의 copytruncate나
   다시 `setup`). 한 줄은 잠금 아래 쓰기 한 번으로 나가므로 fiber · 스레드가 섞어 쓰지 않는다.
9. 설정은 Zig 쪽 프로세스 전역에 둔다(`log.zig`, 한 워드에 묶은 원자 값과 잠금). 한 줄은 `_snapshot` 한 번으로 단계 ·
   형식 · 시각 · 출력 · 색을 함께 읽고, `setup`은 잠금 아래 한 번에 바꾼다. 시각 형식과 색 판단도 Zig에 두어(색은 `setup`
   때 한 번) `os` · `term` · `time` 없이 돈다: 임베딩(`libcyber`)에는 `os`가 없다(리뷰). 파일은 POSIX `O_APPEND`(FIFO에서
   멈추지 않게 `O_NONBLOCK`으로 열고 되돌림), Windows `FILE_APPEND_DATA`로 열어 다른 프로세스와 함께 써도 끝에 붙는다.
   WebAssembly는 `error.Unsupported`. 쓰기 실패는 stderr로, 거기도 실패하면 버린다. CLI의 stderr 훅도 실패에 panic하지
   않게 고쳤다(`eprint`도 같다). std는 `global`을 쓰지 않는다: 힙 값을 담은 전역은 spawn된
   스레드에서 panic하므로 파일 경로를 담을 수 없고, 수만 담은 전역은 잠금이 없다. 한 프로세스의 VM들이 설정을 함께 쓴다
   (stderr와 같다).
10. 문맥 필드: `log.with('request_id', id)`가 필드를 단 `Logger`를 주고, `Logger`도 같은 `debug` · `info` · `warn` ·
    `error` · `with`를 가진다(slog `With`, pino `child`). 필드는 만들 때 두 형식으로 모두 글로 바꿔 둔다(형식이 바뀌어도
    맞게). 이름 붙은 logger 계층 · 핸들러 · 그룹은 두지 않는다.
11. 같은 키는 그대로 두 번 나간다(slog와 같다). `time` · `level` · `msg`와 겹치는 키도 막지 않는다.

## 범위 밖

회전 파일, 핸들러 계층, syslog · journald 직접 연결, 샘플링, 비동기 쓰기.
