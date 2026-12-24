# 표준 모듈 `time` (2026-11-15)

## 배경

스크립트가 시각을 다룰 길이 `os.nanoTime()`(정수 ns)과 `os.FileInfo`의 `mtime_sec` · `mtime_nsec` 두 칸뿐이다. 요구는
셋이다.

- 파일 시각을 비교한다. 어느 파일이 더 새로운지, 얼마나 지났는지를 안다.
- 기록의 날짜를 계산한다. 로그의 타임스탬프를 읽고, 날짜를 더하고 빼고, 다시 쓴다.
- 시간대는 UTC와 고정 오프셋부터 다룬다. 오프셋은 분 단위가 돼야 한다(`+05:30` · `+05:45` · `-03:30`). IANA 시간대 DB는
  이번 범위가 아니다.

구현 전에 Rust · Zig · Nim · Python의 방식과 스펙을 1차 자료로 비교했다(아래). 버전은 2026-11-15 기준이다.

## 비교 검토

### Rust (std 1.100, `jiff` 0.2.45, `chrono` 0.4.45, `time` 0.3.55)

- std는 시계만 준다. `SystemTime`(벽시계, `Ord`, `fs::Metadata::modified()`의 반환형) · `Instant`(단조, 차이만) ·
  `Duration`(부호 없음, u64 초 + u32 ns)이 있고, 달력 · 오프셋 타입은 없다. `SystemTime::duration_since`는 순서가
  뒤집히면 `Err`이다. 벽시계는 뒤로 갈 수 있기 때문이다.
- 달력은 크레이트 셋으로 갈린다.
  - `jiff`: `Timestamp`(순간, ns) · `civil::{Date, Time, DateTime}`(시간대 없음) · `tz::Offset` · `Zoned`(순간 + 시간대)
    · `Span`(단위별 필드) · `SignedDuration`(96비트 ns). 연도는 -9999..9999다. `Timestamp`의 범위는 양끝을 하루 남짓
    줄여(`-009999-01-02T01:59:59Z` ~ `9999-12-30T22:00:00.999999999Z`) 어떤 오프셋을 붙여도 연도가 범위 안이다.
  - `chrono`: `DateTime<Tz>`(`Utc` · `FixedOffset` · `Local`)와 `Naive*`, `TimeDelta`(하루 = 24시간), `Months` · `Days`.
  - `time`: `OffsetDateTime` · `UtcDateTime` · `PlainDateTime`(구 `PrimitiveDateTime`) · `UtcOffset` · `SignedDuration`.
    월 덧셈이 없다.
- 고정 오프셋은 셋 다 초 해상도다. 범위는 jiff · time이 ±25:59:59, chrono가 ±23:59:59다. 그런데 RFC 3339는 초 단위
  오프셋을 적지 못한다. 그래서 chrono는 파싱에서 거부하고, time은 포맷에서 오류를 내고, jiff는 분으로 반올림해 쓴다.
- 산술: 월 · 년 덧셈은 jiff · chrono가 말일로 clamp한다(03-31 + 1개월 = 04-30). 범위를 넘으면 `+`는 panic하고
  `checked_add`는 실패 값을 준다. 날짜의 차이는 jiff `Date::until`이 일수, chrono · time은 duration이다.
- RFC 3339 파싱:
  - 구분자는 `T` · `t` · 공백, UTC는 `Z` · `z`를 받는다. jiff의 `Timestamp` 파싱은 오프셋이 없으면 오류다.
  - 숫자 오프셋은 chrono · time이 `+HH:MM`만 받고, jiff는 `+HH` · `+HHMM` · `+HH:MM`도 받는다. `-00:00`은 셋 다 0이다.
  - 소수 초는 9자리까지이고, 넘는 자리는 버린다.
  - `:60`은 jiff가 59로 clamp하고, time은 59.999999999로 읽고, chrono는 윤초 표현으로 보존한다.
- 형식 문자열은 jiff · chrono가 strftime(`%Y %m %d %H %M %S %f %z %:z %j %a %b %F %T %s` ...)이고, time은
  `[year]-[month]` 꼴의 자체 문법이다.
- 윤초는 std · jiff · time이 세지 않는다.
- 오류는 jiff가 문구를 담은 `Error` 하나, chrono는 주로 `Option`, time은 종류별 타입이다.
- 저자가 적은 교훈(jiff 설계 문서):
  - 순간을 `Instant`라 부르지 않는다. std의 단조 `Instant`와 헷갈린다.
  - 윤초는 쓰임에 비해 API가 복잡해져 뺐다.
  - 실패는 `Option`이 아니라 이유를 말하는 `Result`로 알린다.
  - `Span`에는 `==`가 없다(`120분`과 `2시간`).

### Zig 0.17.1

- std에 datetime이 없다. 제안 #8396은 받아들여지지 않았고, 구현 PR #19549는 "third party date/time package로 유지하라"로
  닫혔다.
- 0.16에서 시계가 `std.Io`로 옮겨졌다. `Io.Clock`(`real` · `awake` · `boot` ...)이 있고, `Io.Timestamp` ·
  `Io.Duration`은 둘 다 `i96` ns다. `real`은 윤초를 무시하는 Unix time이다. 파일 시각은
  `Io.File.Stat.mtime: Io.Timestamp`라 비교가 정수 비교로 끝난다.
- `std.time.epoch`는 초를 연 · 월 · 일로 분해하기만 한다. 연 단위 선형 루프이고 1970 이전은 다루지 못한다. 역변환 · 파싱
  · 포맷 · 오프셋이 없다. `std.tz`에는 TZif 파서만 있고 조회 함수가 없다.
- 패키지는 다음과 같다.
  - `zeit`: `Instant`는 i128 ns + 시간대다. RFC 3339 · strftime · Go 레이아웃을 다룬다. 월 연산이 없다.
  - `zdt`: 단일 `Datetime`이고 연도는 0..9999다. `RelativeDelta`의 월 덧셈은 말일로 clamp한다. strftime을 쓴다.
  - `zig-datetime`: 오프셋이 i16 분이다.
  - `zul`: UTC 전용이고 RFC 3339만 다룬다.
  - `clickingbuttons/datetime`(#19549의 후신): RFC 3339만 다루고, 월 덧셈은 넘침을 이월한다.
- 고정 오프셋은 대부분 i32 초이고, 분 단위는 `zig-datetime` 하나다. 달력 변환은 Neri-Schneider(`zdt` ·
  `clickingbuttons`) · Ben Joffe(`zeit`) · Hinnant(`chrono-zig`) · musl(`zul`)로, 모두 루프 없는 정수 산술이다.
- 시사점: 가져다 쓸 std가 없으니 직접 쓴다. 시계만 Zig 쪽(`Io.Timestamp.now`)에서 받고 달력은 순수 정수 산술이면 된다.

### Nim 2.4 · Nimony

- `std/times`에는 `Time`(i64 초 + ns) · `DateTime`(필드 + `ref Timezone` + `utcOffset`) · `Duration`(초 + ns, 하루 =
  86400초) · `TimeInterval`(달력 단위 필드, 정규화 안 함)이 있다. 문서가 "월 · 년이 필요 없으면 Duration"을 권한다.
- `utcOffset`은 초 단위이고, 부호는 UTC 서쪽이 양수다(`+01:00`이 `-3600`). 문서가 형식 문자열과 반대라고 스스로
  경고한다. Nimony는 이름을 `offsetEast`로 바꿔 동쪽 양수로 뒤집었다("조용한 부호 반전을 막는다").
- 고정 오프셋 시간대가 내장돼 있지 않다. `utc()` · `local()`뿐이고, 고정 오프셋은 `newTimezone`에 클로저 둘을 넘겨 직접
  만든다.
- 월 덧셈은 clamp가 아니라 넘침 이월이다(10-31 + 1개월 = 12-01).
- 형식은 자체 패턴이다(`yyyy-MM-dd'T'HH:mm:sszzz`, 오프셋 `z zz zzz ZZZ`). RFC 3339 전용 함수가 없다. 파싱한 오프셋은
  보존되지 않는다. 순간으로 환산한 뒤 인자의 zone(기본 `local()`)으로 바뀐다.
- `Month`는 1부터, `WeekDay`는 월요일이 0, `getDayOfYear`는 0부터다. `getIsoWeekAndYear`가 있다. 윤초는 없다.
- 시계는 `getTime()` → `Time`과 `std/monotimes`의 `MonoTime`(차이는 `Duration`)이다. 파일은 `getLastModificationTime` →
  `Time`, `fileNewer(a, b)`를 쓴다.
- Nimony `lib/std/times`는 최소 구현이다. `DateTime`의 필드가 공개이고, `now()`가 UTC이며, `$Time`이 `Z`로 출력하고,
  기본 zone이 `utc()`다. `TimeInterval` · 파싱 · 포맷은 아직 없다. Nim 2의 로컬 기본값을 UTC 기본값으로 바꾼 것이 눈에
  띈다.

### Python 3.15

- `datetime`에는 `date` · `time` · `datetime` · `timedelta` · `timezone`이 있다. 연도는 1..9999, 해상도는 1 µs다. 한
  타입이 naive와 aware 두 뜻으로 쓰인다. 섞어 비교하면 `TypeError`다. `utcnow()` · `utcfromtimestamp()`는 naive를
  돌려주어 로컬 시각으로 오해되었고, 3.12에서 deprecated가 되었다.
- `timezone(offset)`은 -24시간과 +24시간 사이다(양끝 제외). 3.7 전에는 정수 분만 받았다.
- `timedelta`는 일 · 초 · µs로 정규화하고 음수는 일만 음수다(`timedelta(microseconds=-1)`이 `(-1, 86399, 999999)`). 월
  산술이 없다.
- 요일과 날짜 번호: `weekday()`는 월요일이 0, `isoweekday()`는 월요일이 1이다. `isocalendar()`와
  `toordinal()`(0001-01-01이 1)이 있고 `tm_yday`는 1..366이다.
- `fromisoformat`(3.11부터)은 구분자로 아무 글자 하나를 받는다. `Z`, 오프셋 `+HH` · `+HHMM` · `+HH:MM`, 소수점 `.` ·
  `,`도 받고, 6자리 넘는 소수는 버린다. `isoformat()`은 µs가 0이면 소수를 빼고 UTC를 `+00:00`으로 쓴다(`Z`가 아니다).
- `strftime` · `strptime`: `%z`는 `+HHMM`으로 출력하고, 파싱에서는 콜론 꼴과 `Z`도 받는다. `%:z`는 3.12부터이고 파싱은
  3.15부터다. `%f`는 1~6자리다. `%j`, `%G %V %u`가 있다. 연도 없는 `%d` 파싱은 3.15부터 오류다.
- 윤초를 지원하지 않는다(초 0..59, `:60`은 오류).
- 시계는 `time.time()`(float) · `time_ns()` · `monotonic()`(PEP 418)이다. `time_ns()`의 근거는 PEP 564에 있다. float은
  104일 뒤 ns를 잃고, i64 ns는 1677~2262년을 담는다. 파일은 `st_mtime`(float, 문서가 부정확하다고 경고) ·
  `st_mtime_ns`(int)다.
- 다시 설계한 쪽인 `whenever`는 `Instant` · `OffsetDateTime` · `ZonedDateTime` · `PlainDateTime`으로 나눴다. 윤초는
  파싱에서 59로 읽는다. 표준의 문제로 든 것은 다음과 같다.
  - naive와 aware가 한 타입이다.
  - 시스템 시간대를 암묵적으로 쓴다.
  - `timezone`이 진짜 시간대가 아니다.
  - `timedelta.seconds`에 함정이 있다.

### 요약

| | Rust | Zig | Nim | Python |
|---|---|---|---|---|
| std의 범위 | 시계 · `Duration`뿐 | 시계 · epoch 분해뿐 | 전부(`times`) | 전부(`datetime`) |
| 순간 | `SystemTime`, jiff `Timestamp` | `Io.Timestamp`(i96 ns) | `Time`(초 + ns) | `time_ns()` 정수, aware `datetime` |
| 달력 타입 | jiff civil + `Zoned`, chrono `DateTime<Tz>` | 패키지 | `DateTime`(zone 포함) | `datetime`(naive · aware 겸용) |
| 고정 오프셋 | 초, ±24~26시간 | 대부분 초 | 초, 서쪽 양수, 내장 없음 | µs, ±24시간 미만 |
| 기본 시간대 | 없음(명시) | 없음 | 로컬(Nimony는 UTC) | naive(로컬로 읽힘) |
| 월 덧셈 | 말일 clamp | 패키지마다 | 넘침 이월 | 없음 |
| 길이 | 초 + ns, jiff는 `Span`도 | i96 ns | `Duration` + `TimeInterval` | 일 · 초 · µs |
| RFC 3339 | 전용 파서 | 패키지 | 패턴으로 | `fromisoformat` |
| 형식 문자열 | strftime(jiff · chrono) | strftime · Go 꼴 | 자체 패턴 | strftime |
| 윤초 | 없음(파싱에서 clamp) | 없음 | 없음 | 없음(오류) |
| 범위 밖 | panic / `checked_*` | 오류 | 예외 | `OverflowError` |

## 결정

1. 타입은 `Time`(순간) · `DateTime`(순간 + 오프셋) · `Date`(달력 날짜) · `Duration`(길이) 넷이다.
   - naive datetime 타입은 두지 않는다. Python의 naive · aware 겸용과 Nim 2의 로컬 기본값은 문서로 남은 함정이다. jiff ·
     whenever · Nimony는 모두 "순간"과 "오프셋이 붙은 달력 시각"을 가른다. 오프셋 없는 기록(`2026-11-15 10:22:01`)은
     읽을 때 오프셋을 정한다(결정 6).
   - 시스템 로컬 시간대는 쓰지 않는다. 시간대 DB가 범위 밖이고, 암묵적인 로컬은 같은 스크립트가 기계마다 다르게 도는
     원인이다.
2. 오프셋은 UTC 동쪽이 양수인 분 단위 `int`다(`+09:00`은 540, `-03:30`은 -210). `-00:00`은 0이다.
   - 범위는 -1439..1439다. ±23:59로 Python · chrono와 같고, RFC 3339 문법이 적을 수 있는 전부다.
   - 초 단위는 두지 않는다. RFC 3339가 적지 못해 Rust 크레이트 셋이 거부 · 오류 · 반올림으로 갈렸다.
   - 부호는 Nim 2의 서쪽 양수를 따르지 않는다(Nimony가 뒤집은 방향).
   - 따로 타입을 두지 않은 것은 값이 정수 하나이고 `t.to_offset(540)`이 그대로 읽히기 때문이다.
3. 표현은 다음과 같다. 이렇게 두면 값이 항상 정규형이고 필드 조합이 틀릴 수 없다. 필드는 private이고 접근은 메서드로
   한다(Nim 2가 setter를 deprecated한 이유와 같다).
   - `Time`과 `Duration`은 초 + ns 두 칸이다(Nim `Time`, jiff, Rust). i64 ns 하나(Go, PEP 564가 적은 1677~2262년)로는
     연도 1..9999를 담지 못한다.
   - `Date`는 1970-01-01부터의 일수 하나다.
   - `DateTime`은 순간 + 오프셋이고, 연 · 월 · 일은 물을 때 계산한다.
4. `Date`의 범위는 0001-01-01..9999-12-31이다(Python · zdt). `Time`은
   0001-01-02T00:00:00Z..9999-12-30T23:59:59.999999999Z로 양끝 하루를 줄였다. 이유는 jiff와 같다. 어떤 오프셋을 붙여도
   연도가 범위 안이라 `t.utc()`가 실패하지 않는다. 달력은 proleptic Gregorian이다.
5. 윤초는 세지 않는다(네 언어 모두). 파싱에서 `:60`은 59로 읽는다(jiff · whenever). Python처럼 거부하면 실제 기록이
   걸린다.
6. `time.parse(s)`는 RFC 3339를 읽고 오프셋이 없으면 오류다(jiff `Timestamp`). `time.parse(s, offset)`은 오프셋 없는
   글을 그 오프셋으로 읽는다(Go `ParseInLocation`). 글에 오프셋이 있으면 그것이 이긴다. 파싱한 오프셋은 `DateTime`에
   남는다(Nim처럼 버리지 않는다). 받는 꼴은 jiff 쪽으로 넓게 잡는다.
   - 구분자 `T` · `t` · 공백
   - `Z` · `z`, `+HH:MM` · `+HHMM` · `+HH`
   - 소수점 `.` · `,`(Python logging · log4j가 `,123`). 소수 9자리 넘는 자리는 버린다.
7. 형식 문자열은 strftime의 부분집합이다(jiff · chrono · Python · zdt · zeit). 모델이 쓰는 코드가 이 꼴이다. Nim 패턴 ·
   Go 레이아웃 · time 크레이트 문법은 받지 않는다.
   - `%f`는 Python대로 6자리이고, `%3f` · `%6f` · `%9f`는 chrono 꼴이다.
   - 이름은 영어만 쓴다(로캘 없음).
   - 모르는 지정자는 조용히 지나가지 않고 `error.Format`이다.
   - 형식에 오프셋이 없으면 `parse_format`은 UTC로 읽는다(Go · Nimony).
8. `format()`은 RFC 3339로 출력한다. UTC는 `Z`로 쓴다(jiff · time · Nim). Python의 `+00:00`도 같은 뜻이지만 짧은 쪽을
   골랐다. 소수는 0이면 빼고, 아니면 뒤의 0을 뗀 만큼 쓴다(jiff).
9. 산술은 `Time ± Duration`, `Time - Time` → `Duration`, 비교 연산자를 둔다. `Duration`의 하루는 86400초다.
   - 달력 산술은 `add_days` · `add_months` · `add_years`(`Date`와 `DateTime`)로 한다. 월 · 년은 말일로 clamp한다(jiff ·
     chrono · zdt). Nim의 넘침 이월은 10-31 + 1개월이 12-01이 돼 "다음 달"을 건너뛴다.
   - `Date - Date`는 일수 `int`다(jiff `until`의 기본 단위).
   - `Span` · `TimeInterval` 같은 단위별 길이 타입은 두지 않는다. 고정 오프셋에서는 하루가 늘 24시간이라 `add_days`와
     `+ days(n)`이 같다.
10. 범위를 넘으면 연산자는 panic한다(Rust `+`). 이름 있는 메서드(`add` · `add_days` · `to_offset` ...)와 생성 함수는
    `error.Range`를 돌려준다(Rust `checked_add`). Cyber의 `int`는 넘치면 조용히 돌아가므로 모듈 안에서 곱셈 전에 한도를
    본다.
11. 오류 값은 셋이다. 위치와 문구는 `json` · `regex`처럼 `time.Diag{msg, pos}`에 담는다.
    - `error.Syntax`: 글이 형식과 다르다.
    - `error.Range`: 값이 범위 밖이다(13월, 2월 30일, 오프셋 1500).
    - `error.Format`: 형식 문자열이 틀렸다.
12. `DateTime`의 순서 연산자(`<` · `<=` · `>` · `>=`)와 `-`는 순간만 본다. 오프셋 · zone은 보지 않는다. `==`는 구조
    비교라(연산자 오버로드 대상이 아니다) 순간이 같아도 오프셋이 다르면 다르다. 그래서 `a <= b`이고 `b <= a`인데
    `a != b`일 수 있고, 순간의 같음은 `a.time() == b.time()`으로 쓴다(셋째 단계).
13. 시계는 `time.now()` → `Time`(벽시계)과 `time.monotonic()` → `Duration`(단조, 기준점 없음, 차이만)이다. Rust · Nim ·
    Python · Zig가 모두 둘을 가른다. 벽시계는 뒤로 갈 수 있으므로 걸린 시간은 `monotonic()`으로 잰다. Zig 바인딩
    `real_ns_` · `mono_ns_`(`Io.Timestamp.now(io, .real | .awake)`)만 네이티브고 나머지는 순수 Cyber다. 달력 계산은
    문자열 하나에 수십 번의 정수 연산이라 `regex` · `peg`처럼 Zig로 옮길 이유가 없다.
14. 파일 시각은 `os.FileInfo`에 정수 칸(`mtime_sec` · `mtime_nsec` ...)만 두고,
    `time.unix(info.mtime_sec, info.mtime_nsec)`로 `Time`을 만든다(범위 밖이면 `error.Range`).
    - 처음에는 `FileInfo.mtime()` · `atime()` · `ctime()` → `!time.Time`(Rust `modified()`, Nim
      `getLastModificationTime`)을 두었으나 뺐다(2026-11-16). 그 세 메서드 때문에 `os`가 `use time`을 하게 되어,
      `use os`를 쓰는 모든 프로그램이 약 2,000줄인 `time.cy`를 컴파일했다. 변환은 `time` 쪽 함수 하나로 충분하다.
15. 요일은 enum `Weekday`다(월요일이 0: Nim · Python `weekday()`). `iso_weekday()`는 1..7이다. 월 · 일 · 연중 일은 1부터
    센다(Nim의 0부터 `yearday`를 따르지 않는다). ISO 주는 `iso_week()` → `IsoWeek{year, week}`로 얻는다.
16. 달력 변환은 Howard Hinnant의 `days_from_civil` · `civil_from_days`를 쓴다(루프 없는 정수 산술, era 400년).
    Neri-Schneider가 더 빠르지만 VM에서는 차이가 없고 Hinnant 쪽이 검증하기 쉽다. Zig std의 연 단위 루프는 따르지
    않는다.
17. 다음은 받지 않기로 했다.
    - IANA 시간대와 DST: 다음 단계로 미룬다. 그때 `DateTime`에 zone을 더하는 길은 열려 있다. 오프셋은 순간에서 구한
      값으로 남는다.
    - 로컬 시간대, 윤초, 로캘
    - ISO 8601의 주 날짜 · 서수 날짜 · 기간(`P1D`) 파싱
    - 2자리 연도의 자유 해석(`%y`는 POSIX 규칙)

## API

```cy
use time

-- 시계
time.now()                          --> Time
time.monotonic()                    --> Duration        차이만 뜻이 있다

-- Time: 순간
time.unix(sec)  time.unix(sec, nsec)  time.unix_millis(ms)      --> !Time
t.unix()  t.unix_millis()  t.subsec_nanos()                     --> int
t + d  t - d                        --> Time            범위를 넘으면 panic
t - u                               --> Duration
t < u  t <= u  t > u  t >= u  t == u
t.add(d)                            --> !Time
t.utc()                             --> DateTime
t.to_offset(540)                    --> !DateTime
t.format()                          --> str             2026-11-15T01:22:03.5Z
t.format('%Y-%m-%d')                --> !str            UTC로

-- DateTime: 순간 + 오프셋
time.datetime(y, mo, d, h, mi, s)                 --> !DateTime   UTC
time.datetime(y, mo, d, h, mi, s, ns, offset)     --> !DateTime
time.parse(s)  time.parse(s, offset)              --> !DateTime   RFC 3339
time.parse_format(s, fmt)  time.parse_format(s, fmt, offset)      --> !DateTime
dt.year() month() day() hour() minute() second() nanosecond() offset()   --> int
dt.weekday()                        --> Weekday
dt.day_of_year()                    --> int
dt.date()                           --> Date
dt.time()                           --> Time
dt.utc()                            --> DateTime
dt.to_offset(m)                     --> !DateTime       같은 순간, 다른 오프셋
dt.replace_offset(m)                --> !DateTime       같은 시계 값, 다른 순간
dt + d  dt - d                      --> DateTime
dt - ds                             --> Duration        순간의 차이
dt < ds  dt <= ds  dt > ds  dt >= ds    순간으로 비교(`==`은 오프셋 · zone까지)
dt.add(d)  dt.add_days(n)  dt.add_months(n)  dt.add_years(n)   --> !DateTime
dt.format()                         --> str             2026-11-15T10:22:03+09:00
dt.format(fmt)                      --> !str

-- Date
time.date(y, m, d)                  --> !Date
time.parse_date(s)                  --> !Date           YYYY-MM-DD
d.year() month() day() day_of_year() iso_weekday()     --> int
d.weekday()                         --> Weekday
d.iso_week()                        --> IsoWeek{year, week}
d.add_days(n)  d.add_months(n)  d.add_years(n)         --> !Date
d - e                               --> int             일수
d < e ...
d.at(h, mi, s)  d.at(h, mi, s, ns, offset)             --> !DateTime
d.format()  d.format(fmt)           --> str  !str

-- Duration
time.nanos(n) micros(n) millis(n) seconds(n) minutes(n) hours(n) days(n)   --> Duration
d.secs()  d.millis()  d.subsec_nanos()                 --> int      0 쪽으로 버림
d.to_float()                        --> float           초
d + e  d - e  -d  d * n  d < e ...  d.abs()
d.format()                          --> str             1h2m3.5s

-- 그 밖
time.is_leap_year(y)  time.days_in_month(y, m)
time.parse_offset('+05:30')         --> !int            330
time.format_offset(330)             --> str             +05:30
모든 parse 함수는 마지막 인자로 &&time.Diag를 받는 꼴이 있다.
```

형식 지정자:

| | |
|---|---|
| 날짜 | `%Y`(4자리) `%y`(2자리, 69..99는 19xx) `%m` `%d` `%e`(공백 채움) `%j`(연중 일) `%b` `%h` `%B` `%a` `%A` `%U`(일요일 시작 주) `%W`(월요일 시작 주) |
| 시각 | `%H` `%I` `%p` `%M` `%S` `%f`(6자리, 파싱은 1~9) `%3f` `%6f` `%9f` |
| 오프셋 | `%z`(`+0900`) `%:z`(`+09:00`). 파싱은 둘 다 `Z` · `+0900` · `+09:00` · `+09`. `%Z`(zone 약어)는 출력 전용 |
| 묶음 | `%F`(`%Y-%m-%d`) `%T`(`%H:%M:%S`) `%R`(`%H:%M`) `%D`(`%m/%d/%y`) |
| 그 밖 | `%s`(Unix 초) `%n` `%t` `%%` `%u`(1..7) `%w`(0..6, 일요일 0) `%G` `%V`. 파싱에서 `%u` · `%w` · `%U` · `%W` · `%V` · `%G`는 날짜를 정한다("넷째 단계") |

## 구현

- `src/std/time.cy`에는 타입 · 달력 변환 · RFC 3339 · strftime 파서와 포매터가 있다. `src/std/time.zig`에는 시계 둘과
  바인딩(`cl_mod_bind_time`)이 있다.
- 나눗셈은 0 쪽으로 버리므로 음수(1970 이전, 음의 길이)에는 `floor_div`를 쓴다.
- `Duration`은 Python `timedelta`처럼 ns가 늘 0 이상인 정규형이다(-0.5초는 `sec=-1, nsec=500000000`). 그래서 `==`가 구조
  비교로 맞다.
- `parse_format`에 연 · 월 · 일이 없으면 1970-01-01, 시각이 없으면 00:00:00이다. syslog의 `Nov 15 10:22:01`을 읽을 수
  있게 하려는 것이다. Python 3.15는 연도 없는 날짜를 오류로 바꿨지만 그 기록을 읽을 다른 길이 없다.
- wasm(freestanding)은 호스트의 `hostMilliTimestamp` 하나가 두 시계를 ms 해상도로 준다.

## 검증

- `modules/time.cy`: API · 경계(연도 1 · 9999, 윤년, 1970 이전) · 오류 값과 문구를 본다.
- Python `datetime`과 차분 시험을 했다(`src/tools/time_fuzz_gen.py` · `time_fuzz_run.cy`). 무작위 순간과 오프셋에서 달력
  분해 · 요일 · 연중 일 · ISO 주 · `strftime` 출력 · RFC 3339 왕복을 비교한다. 78,000건에서 차이가 없었다(Debug 63,000 ·
  ReleaseSafe 15,000).
- 13단계 검증을 통과했다(wasm32-wasi 포함).

## 작업 중 찾은 결함

- F-154: 괄호 묶음이 식 중간의 왼쪽 피연산자면 뒤의 연산자를 모두 가져갔다. 그래서 `doy - (153 * mp + 2) / 5 + 1`이 이틀
  어긋났다. `ea14352a`에서 먼저 고쳤다.

## 둘째 단계: IANA 시간대 (2026-11-15)

첫 단계는 UTC와 고정 오프셋까지였다. 이어서 DST가 있는 시간대를 넣었다. 시간대 DB를 다루는 방식을 다시 1차 자료로
비교했다. 대상은 Rust `jiff` · `chrono-tz` · `tz-rs`, Python `zoneinfo` · `whenever`, Zig `std.tz` · `zeit` · `zdt` ·
`chrono-zig`, Nim `times` · `timezones`이고, 바이너리 하나로 배포되는 런타임의 기준으로 Go를 더했다.

### 비교

| | 데이터 | 로컬 시간대 | 겹침 · 건너뜀 | 달력 산술 |
|---|---|---|---|---|
| jiff | `TZDIR` → `/usr/share/zoneinfo` 등. Windows에서만 번들(207 kB) | `TZ`(이름 · 경로 · POSIX 규칙) → `/etc/localtime` 링크. 실패하면 `Etc/Unknown` | `Compatible`(기본) · `Earlier` · `Later` · `Reject` | 일 · 월은 시계 값 유지 뒤 `Compatible`, 시간 이하는 경과 시간 |
| chrono-tz | 빌드 때 컴파일해 내장, 시스템 DB를 읽지 않음 | 없음(`iana-time-zone`이 이름만) | `Single` · `Ambiguous` · `None`(건너뜀은 값 없음) | 결과가 없거나 겹치면 `None` |
| Python `zoneinfo` | `TZPATH` → `tzdata` 패키지(348 kB). Windows는 패키지 필수 | 없음(`astimezone()`은 고정 오프셋) | `fold` 0 · 1, 건너뜀은 오류 없이 앞 규칙으로 | `+ timedelta`가 시계 값 연산(DST 무시) |
| whenever | 위와 같음 | `SYSTEM_TZ` | `compatible`(기본) · `earlier` · `later` · `raise` | 정확 단위는 경과 시간, 달력 단위는 시계 값 |
| Zig `std.tz` | TZif 파서뿐(v1~3, 조회 함수 · POSIX 규칙 파서 없음) | 없음 | 없음 | 없음 |
| zeit · chrono-zig | 시스템 폴더(`TZDIR` 또는 목록), 내장 없음 | `TZ` → `/etc/localtime`, Windows API | 없음 | 없음 |
| zdt | 내장(약 700 kB) 또는 시스템 | `/etc/localtime` | `dst_fold` 없으면 `AmbiguousDatetime`, 건너뜀은 `NonexistentDatetime` | `addRelative`는 시계 값 |
| Nim | std는 `local()`뿐(C `localtime`). `timezones`는 JSON 2.3 MB 내장 | C 라이브러리 | 문서화 안 됨 | 시계 값 |
| Go | 시스템 폴더 → 내장 `time/tzdata`(450 kB, 선택) | `TZ`(이름 · 경로) → `/etc/localtime`, 실패하면 UTC | "둘 중 하나, 어느 쪽인지 보장하지 않음" | `AddDate`는 시계 값 |

- TZif 읽기는 모두 같다. v2 이상이면 64비트 블록만 읽는다. 마지막 전이 뒤는 footer의 POSIX TZ 규칙으로 계산한다. 윤초
  레코드는 무시한다. Zig `std.tz`는 조회와 규칙 계산이 없어 가져다 쓸 것이 파서뿐이다.
- 이름 검증은 저마다 다르다. Go는 `..`와 앞의 `/` · `\`를 거부한다. Python은 정규화한 뒤 폴더 밖이면 거부한다. zdt ·
  chrono-zig는 `[A-Za-z0-9+-_/]`만 받는다. jiff는 폴더를 미리 훑은 목록에서만 찾는다.
- 값의 동등: jiff `Zoned`와 whenever는 순간만 비교한다(whenever는 `strict_eq`가 따로 있다). Python은 같은 zone
  객체인지에 따라 달라진다.

### 결정

18. 데이터는 시스템의 zoneinfo 폴더에서 읽는다. `TZDIR`을 먼저 보고, 그다음 `/usr/share/zoneinfo` ·
    `/usr/share/lib/zoneinfo` · `/usr/lib/locale/TZ` · `/etc/zoneinfo`를 본다(Go · zeit의 목록).
    - DB는 내장하지 않는다. 200~700 kB가 바이너리에 붙고, tzdata는 한 해에 여러 번 바뀐다.
    - 그래서 Windows와 wasm에는 이름으로 읽을 DB가 없고 `time.zone(name)`이 `error.NotFound`다. 그 자리는
      `time.zone_from_tzif(name, bytes)`(Python `from_file`, tz-rs의 읽기 함수 주입)와 `time.zone_from_posix(rule)`로
      메운다.
    - `UTC`는 DB 없이도 있다(Go).
19. 이름은 네이티브 쪽에서 검증한다. 글자 · 숫자 · `+ - _`와 `/`만 받고, 빈 조각과 앞뒤 `/`는 받지 않으며,
    255바이트까지다. `.`을 받지 않으므로 폴더 밖으로 나가지 못한다(zdt · chrono-zig 방식). `time`은 임베딩된 스크립트도
    쓰는 기본 모듈이다. 그래서 이 모듈이 읽는 파일을 다음으로 한정한다.
    - zoneinfo 폴더 안의 TZif(매직 4바이트 확인, 1 MiB까지)
    - `time.local()`의 `/etc/localtime`과 `TZ`가 가리키는 파일
20. TZif는 v1(32비트)과 v2 이상(64비트 블록 + footer)을 읽는다. 윤초 레코드는 건너뛴다. 읽을 때 한 번 전체를
    검사한다(개수와 길이, 전이의 오름차순, 타입 번호, 약어 표의 끝, 오프셋 범위). 틀리면 `error.Syntax`다.
21. `Zone`은 파일 바이트를 `str` 하나로 들고, 전이를 물을 때 거기서 읽는다(이진 탐색). 배열로 풀지 않은 이유는 `==`다.
    slice는 참조로 비교되고 문자열은 내용으로 비교된다. 그래서 바이트를 문자열로 들면 같은 파일을 따로 읽은 두 zone이
    같다고 나온다. Python은 "같은 zone"을 객체 동일성으로 판정해 캐시가 의미를 좌우하는데, 그 문제를 피한다. 캐시는 두지
    않는다(전역 상태).
22. 오프셋은 분 단위를 유지한다. DB의 초 단위 오프셋(LMT, 대개 1920년 이전. `America/New_York` 1883년 이전 -4:56:02)은
    분으로 반올림한다. 그 시절의 시각은 실제보다 30초까지 어긋난다. jiff도 출력에서는 분으로 반올림한다.
23. `DateTime`이 zone을 품는다(jiff `Zoned`, Go `Location`, Python aware `datetime`). `utc()` · `to_offset` ·
    `replace_offset`은 zone을 뗀다. `t.to_zone(z)`가 만든 값의 산술은 둘로 나뉜다. jiff · whenever와 같은 나눔이고,
    Python의 `+ timedelta`가 DST를 무시하는 것은 따르지 않는다.
    - `add_days` · `add_months` · `add_years`는 시계 값을 유지한 뒤 zone에서 다시 해석한다.
    - `+ Duration` · `add`는 경과 시간을 더한 뒤 그 순간의 오프셋을 다시 구한다.
24. 시계 값을 순간으로 바꿀 때 기본은 `compatible`이다(jiff · whenever · RFC 5545, Python `fold=0`과 같은 결과). 겹치면
    앞쪽을 고르고, 건너뛰면 시계를 돌리지 않았을 때의 시각을 쓴다(02:30 → 03:30).
    - `Disambiguation`은 jiff의 넷(`compatible` · `earlier` · `later` · `reject`)이다. `reject`의 오류는
      `error.Ambiguous` · `error.Skipped`다(zdt · whenever처럼 둘을 가른다).
    - Go처럼 "어느 쪽인지 보장하지 않음"이나 chrono처럼 건너뜀에 값을 주지 않는 쪽은 따르지 않는다.
25. 로컬 시간대는 `time.local()` → `!Zone`으로 명시해서 얻는다. 결정 1의 "암묵적 로컬 없음"은 그대로다.
    - `TZ`가 있으면 그것을 쓴다. 빈 값은 UTC이고, 앞의 `:`는 뗀다. 절대 경로는 TZif 파일로, 아니면 zone 이름으로, 그것도
      아니면 POSIX 규칙으로 읽는다.
    - `TZ`가 없으면 `/etc/localtime`을 쓴다(링크 대상의 `zoneinfo/` 뒤가 이름).
    - 알 수 없으면 Go처럼 조용히 UTC로 가지 않고 `error.NotFound`다(jiff `try_system`).
    - Windows의 레지스트리 → IANA 이름 매핑(CLDR `windowsZones`, chrono-zig는 70 kB 표)은 넣지 않았다.
26. `%Z`는 출력 전용이다. zone의 약어(`KST` · `EDT`)를 쓰고, zone이 없으면 `UTC` 또는 오프셋을 쓴다. 약어는 여러 zone이
    같이 써서(`CST`) 파싱하지 않는다. `format()`은 RFC 3339 그대로다(RFC 9557의 `[Asia/Seoul]` 꼬리는 붙이지 않는다).
27. 규칙 계산은 Go `tzset`처럼 그 순간의 해에서 시작 · 끝 시각을 구해 비교한다. `Mm.w.d` · `Jn` · `n`을 받고, 시각은
    -167..167시간이다(v3). 날 없이 DST만 있는 규칙(`EST5EDT`)은 C 라이브러리들처럼 미국 규칙으로 읽는다.

28. RFC 9557(`2026-07-04T08:00:00-04:00[America/New_York]`)은 `format()` · `parse()`와 따로 `dt.format_zoned()` ·
    `time.parse_zoned(s)`로 둔다. 결정 26의 "`format()`은 RFC 3339 그대로"는 유지한다. 로그와 JSON에 들어가는 기본
    출력에 괄호가 붙으면 RFC 3339만 읽는 쪽이 깨지기 때문이다. 규칙은 jiff의 `Zoned` 출력 · 파싱과 같다.
    - 출력: zone이 DB에서 읽은 것(`time.zone` · `time.local`, `Zone.db`)이고 이름이 DB 이름 모양일 때만 괄호를 붙인다.
      `zone_from_tzif` · `zone_from_posix`의 zone과 이름을 모르는 로컬 zone은 `format()`과 같다. 괄호가 붙으면 UTC도
      `Z`가 아니라 `+00:00`으로 쓴다(RFC 9557에서 `Z`는 "그 장소의 오프셋을 모름").
    - 출력에서 바꾼 것: 처음에는 `zone_from_tzif`에 준 이름도 그대로 썼다. 그러면 `[Office]`처럼 `parse_zoned`가 찾지
      못하는 글이 나와 바꿨다(2026-11-16). 그 대가로 같은 바이트라도 DB에서 읽은 zone과 데이터로 만든 zone은 `==`에서
      다르다.
    - 파싱: 오프셋은 겹친 시각의 어느 쪽인지를 정한다. zone은 `time.zone(name)`으로 읽으므로 DB가 없으면
      `error.NotFound`다.
      - 글의 오프셋이 zone의 그 순간 오프셋과 다르면 `error.Conflict`다(jiff `OffsetConflict::Reject`). 글이 쓰인 뒤
        zone의 규칙이 바뀐 것이라 조용히 한쪽을 고르지 않는다.
      - `Z`면 순간을 지키고 zone이 오프셋을 준다.
      - 오프셋이 없으면 zone 안의 시계 값으로 읽는다(`compatible`).
      - `[+09:00]`은 고정 오프셋이다.
      - `[u-ca=gregory]` 같은 다른 꼬리는 건너뛰고, `!`가 붙은 모르는 꼬리는 오류다(RFC 9557의 critical flag).
    - `time.parse`는 괄호를 읽지 않는다. 어디로 가라는 문구와 함께 `error.Syntax`를 낸다.

### API(추가)

```cy
time.zone('Asia/Seoul')                 --> !Zone           시스템 DB, 없으면 error.NotFound
time.local()                            --> !Zone
time.zone_from_tzif(name, bytes)        --> !Zone
time.zone_from_posix('EST5EDT,M3.2.0,M11.1.0')   --> !Zone
z.name()  z.offset_at(t)  z.is_dst(t)  z.abbreviation(t)
z.datetime(y, mo, d, h, mi, s)          --> !DateTime       compatible
z.datetime(y, mo, d, h, mi, s, ns, .reject)      --> !DateTime
t.to_zone(z)  dt.to_zone(z)             --> DateTime        같은 순간
dt.replace_zone(z)                      --> !DateTime       같은 시계 값
dt.zone()                               --> ?Zone
dt.format_zoned()                       --> str             2026-07-04T08:00:00-04:00[America/New_York]
time.parse_zoned(s)                     --> !DateTime       error.Conflict · error.NotFound
d.at(h, mi, s, z)                       --> !DateTime
```

### 검증(추가)

- `modules/time.cy`: POSIX 규칙 zone으로 전이의 경계, 겹침 · 건너뜀의 네 방식, zone 안의 산술, 규칙의 여러 꼴을
  본다(모든 대상).
- `modules/time_zone.cy`: `src/test/assets/time-zone`의 TZif 넷(tzdata 2026f)을 읽어 Python `zoneinfo`가 같은 파일에서
  낸 값과 비교한다. 잘린 파일은 `error.Syntax`다. `os.read_file`을 쓰므로 `regex_spec.cy`와 같은 조건에서 돈다.
- Python `zoneinfo`와 차분 시험을 했다(`src/tools/time_zone_fuzz_gen.py` · `time_zone_fuzz_run.cy`). 40,000건에서 차이가
  없었고(Debug 28,000 · ReleaseSafe 12,000), 왕복 검사를 넣은 뒤 16,000건을 더 돌렸다. 비교한 것은 다음과 같다.
  - 시스템 DB의 모든 zone에서 고른 순간(절반은 전이 근처)의 오프셋 · 약어 · DST
  - 시계 값을 `fold` 0 · 1로 읽은 순간(네 방식과 비교)
  - `format_zoned` → `parse_zoned` 왕복
- 13단계 검증을 통과했다.
- `time.zig`의 이름 검증 단위 테스트는 `lib-test`에서 돈다.

### 작업 중 찾은 결함(추가)

- F-155: `bool` · enum · `error` · raw 정수 필드가 있는 구조체의 `==`가 컴파일 오류였다(core `@eq`). `Zone`에 `bool`
  필드를 두다가 찾았고 먼저 고쳤다.

### 보류: `DateTime` 안의 `Zone` 크기 (2026-11-16)

`DateTime`은 `Zone` 값 전체(int 10여 칸, `str` 둘, `Rule` 안의 `str` 둘과 `RuleDay` 둘)를 품는다. 고정 오프셋 값도 빈
`Zone`을 품어서 3칸이면 될 값이 30칸 가까이 된다. 리뷰에서 `?Zone`이나 공유 참조를 제안받았으나 지금은 바꾸지 않는다.

- `^ZoneData` 같은 공유 참조는 `==`가 identity 비교다(core `@eq`: "Comparing references returns true if they refer to
  the same instance"). `==`는 오버로드할 수 없으므로, `time.zone('Asia/Seoul')`을 두 번 부르면 다른 zone이 되고
  `parse_zoned(s) == dt.to_zone(z)` 같은 비교가 깨진다. 결정 21이 피하려던 Python의 객체 동일성 문제를 다시 들이게 된다.
  같게 만들려면 이름 · 바이트로 zone을 모으는 캐시가 필요한데, 그것은 `global`(안전하지 않은 전역 상태)이다.
- `?Zone`은 payload를 inline으로 두므로 크기가 줄지 않는다.
- 실제 비용은 생각보다 작다. `str` 복사는 refcount만 올리고, `str` 비교(`@memByteEqs`)는 같은 버퍼면 포인터 비교로
  끝난다. 한 zone에서 나온 값끼리의 `==`는 3.5 kB를 읽지 않는다. 남는 것은 struct 칸 복사와 retain 네 번이다.
- 다시 볼 때: `==` 오버로드나 값 의미의 공유 참조가 생기면 `Zone`을 `^` 한 칸으로 줄인다. `p_*` 칸은 TZif 헤더에서 다시
  구할 수 있어 줄일 수 있으나, 그만큼 `info_at`마다 헤더를 읽는다.

## 남은 일

- 내장 tzdata(Windows · wasm에서 이름으로 찾기)와 Windows의 로컬 시간대. 크기(200~700 kB)와 갱신 주기를 보고 정한다.
- 기간 표기(`PT1H`). 주 날짜 파싱은 2026-11-26 "넷째 단계"에서 다룬다.
- 한 전이 앞뒤 하루 안에 전이가 또 있으면 `at_local`이 가까운 쪽 하나만 본다. tzdata 2026f에는 그런 zone이 차분 시험에서
  드러나지 않았다.

## 셋째 단계: `DateTime`의 순서와 `%U` · `%W` (2026-11-26)

HANDOFF "알려진 한계"의 두 줄을 닫는다. 하나는 `DateTime`에 순서 연산자가 없어 `a.time() < b.time()`으로 쓴 것이고, 다른
하나는 `format`에 `%U` · `%W`가 없던 것이다.

### 비교

- Rust: chrono `DateTime<Tz>`의 `PartialEq` · `Ord`는 시간대가 달라도 순간으로 비교한다(같은 순간이면 `==`). `a - b`는
  `TimeDelta`다. jiff `Zoned`도 비교는 순간으로 한다. `strftime`의 `%U` · `%W`는 출력과 파싱 모두 있고, 파싱은 연도와
  요일이 함께 있어야 날짜가 정해진다.
- Zig 0.17.1: std에 달력 날짜 · 시간 타입이 없다(`std.time.epoch`는 Unix 초를 연 · 일로 나누는 것뿐). `strftime`도 없다.
- Nim 2.4: `times`의 `DateTime`은 `<` · `<=` · `==`가 모두 `toTime`(순간) 비교다. `-`는 `Duration`이다. 형식은
  `yyyy-MM-dd` 꼴의 자체 패턴이고 주 번호 토큰은 없다.
- Python 3.15: aware `datetime`의 비교와 뺄셈은 UTC 순간으로 한다. 단 두 값의 `tzinfo`가 같은 객체면 벽시계 값으로
  비교한다(inter-zone · intra-zone 비교가 다르다). naive와 aware는 `==`가 거짓이고 `<`는 `TypeError`다. `strftime`은 C의
  것을 쓴다. `strptime`은 `%U` · `%W`를 연도 · 요일과 함께일 때만 날짜 계산에 쓴다.
- 참고로 Java `ZonedDateTime`과 JS Temporal `ZonedDateTime`은 `equals`가 zone까지 보고, 순서(`isBefore` · `compare`)는
  순간으로 정한다.

### 결정

1. `DateTime`에 `<` · `<=` · `>` · `>=`를 둔다. 순간만 본다(오프셋 · zone은 보지 않는다). Rust · Nim · Python과 같다.
2. `==`는 그대로 둔다. 언어의 `==`는 오버로드할 수 없고 모든 칸을 비교한다(`docs/docs.md` "Comparison operators").
   그래서 같은 순간의 `+09:00` 값과 `Z` 값은 `a <= b and a >= b`이면서 `a != b`다. Java · Temporal과 같은 나눔이고,
   순간의 같음은 지금처럼 `a.time() == b.time()`으로 쓴다. DB에서 읽은 zone과 `zone_from_tzif`의 zone이 `==`에서 다른
   것도 그대로지만, 순서 비교에는 영향이 없다.
3. 같은 이유로 `DateTime - DateTime -> Duration`도 둔다(`self.time() - o.time()`). Rust · Nim · Python 모두 있다.
   `Time - Time`과 같은 범위라 panic이 없다(`Duration`은 약 1만 년).
4. `format`에 `%U`(일요일 시작)와 `%W`(월요일 시작)를 C · POSIX 정의대로 둔다. 연중 일(0부터)에 7을 더하고, 그 주의 시작
   요일까지의 날 수를 빼고, 7로 나눈다. 첫 일요일 · 월요일 앞의 날은 00주이고 범위는 00~53이다. macOS `date`와 아홉
   날짜를 대조했다.
5. `parse_format`은 `%U` · `%W`를 `%u` · `%w` · `%G` · `%V`와 함께 읽어 날짜를 정한다(규칙은 "넷째 단계").

### 검증

`src/test/modules/time.cy`가 다음을 본다.

- 순서 넷, 같은 순간의 `<=`와 `>=`, `-`의 부호
- `%U` · `%W` 열 날짜(연초가 일 · 월 · 토요일인 해, 연말 53주)
- `parse_format`의 오류

## 넷째 단계: `parse_format`의 주 날짜 (2026-11-26)

`parse_format`에서 `%U` · `%W` · `%V` · `%G` · `%u` · `%w`가 날짜를 정하게 한다. 주 번호만으로는 날짜가 정해지지
않으므로 요일을 날짜 계산에 넣는 길을 만들었다.

### 비교

- Python 3.15 `strptime`: `%U` · `%W`는 연도와 요일이 함께일 때만 날짜에 쓰고, 아니면 버린다. `%G` · `%V`는
  요일(`%A %a %w %u`)과 함께여야 하고 `%Y` · `%U` · `%W`와 섞으면 `ValueError`다. 날짜와 요일이 함께 있을 때 서로
  맞는지는 보지 않는다. 주 00에서 1월 1일보다 앞선 요일은 앞 해의 날짜로 넘어간다.
- Rust chrono `Parsed`: 연도 · 주 · 요일, ISO 연도 · 주 · 요일, 연 · 월 · 일 중 하나로 날짜를 정한다. 둘 이상이 있으면
  모두 같은 날짜를 가리켜야 한다(아니면 `IMPOSSIBLE`). 요일과 날짜가 다르면 오류다. 주 00 앞이나 53 뒤로 넘는 날도
  오류다.
- Zig 0.17.1: 파서가 없다.
- Nim 2.4 `times.parse`: 주 번호 토큰이 없다.

### 결정

1. `%u` · `%w`는 요일이다. `%U` · `%W`는 `%Y`(`%y`)와, `%V`는 `%G`와 함께 날짜를 정한다. 요일이 없으면
   `error.Format`이다. Python처럼 조용히 버리지 않는다. 형식에 주가 있다면 쓰려는 것이기 때문이다.
2. 주와 `%m` · `%d` · `%e` · `%b` · `%j`는 함께 쓸 수 없다(`error.Format`, `%j`와 `%m`의 규칙과 같다). `%G`와 `%Y`, 두
   종류의 주(`%U` · `%W` · `%V`)도 함께 쓸 수 없다. chrono처럼 일치를 검사하는 길도 있으나 쓸 곳이 없고 규칙만 는다.
3. 주에 없는 날(주 00의 1월 1일 앞, 53주의 12월 31일 뒤, 52주 해의 ISO 53주)은 `error.Range`다. 앞뒤 해로 넘기지
   않는다(chrono와 같다). `format`이 내는 글은 언제나 다시 읽힌다.
4. 연도와 월 · 일(또는 `%j`)이 다 있으면 요일은 그 날짜의 요일이어야 한다(chrono와 같다, 깨지는 변경). 연도가 없는
   형식(syslog)은 기본값 1970년이라 요일을 검사하지 않고 버린다.

### 검증

`src/test/modules/time.cy`가 네 형식으로 2023-12-25부터 800일 왕복, 주 00 · 53 · ISO 53주의 경계, 오류 문구 아홉을 본다.
scratchpad에서 1999-12-20부터 4000일 × 여섯 형식 왕복도 했다.

## `parse_duration` · `sleep` (2026-11-28)

Alarm Clock 예제(`examples/alarm.cy`)가 계기다(사용자: "다음 예제 진행해 (Alarm Clock)"). `25m` · `1h30m`을 받으려
했는데 `Duration.format()`의 역이 없었다. 또 `os.sleep`은 나노초 `int`만 받아
`d.secs() * 1_000_000_000 + d.subsec_nanos()`를 손으로 썼다.

비교:

- 기간 파싱: Go에는 `time.ParseDuration`이 있다(`ns us µs ms s m h`, 소수, 부호, `0`만 단위 없이). Rust · Python · Zig ·
  Nim 표준에는 없다(Rust는 `humantime` 크레이트).
- 잠들기: Go `time.Sleep(d)`, Rust `thread::sleep(Duration)`, Zig `std.Io.sleep(io, d, clock)`, Python
  `time.sleep(secs)`, Nim `os.sleep(ms)`.

결정:

1. `time.parse_duration(s) -> !Duration`과 `(s, diag &&Diag)`를 둔다. Go의 문법을 따른다.
   - 단위는 `h` `m` `s` `ms` `us` `µs` `ns`다. 수마다 소수를 쓸 수 있고, 부호는 앞에 하나만 온다. `0`은 단위 없이 쓴다.
   - `format()`이 쓰는 것(`1h2m3.5s`, `0.000002s`, 2026-11-29부터는 `2µs`, `project_duration_format.md`)을 모두 읽는다.
   - 일(`d`)은 받지 않는다(Go와 같다, `format`도 쓰지 않는다). 공백도 받지 않는다.
2. 오류는 모듈의 관례대로 `error.Syntax` · `error.Range`와 `Diag`다. 범위는 `Duration`의 범위(87649416h)이고 Go의
   290년보다 넓다.
   - 계산은 단위마다 정수로 한다. 나노초 아래 소수 자릿수는 버린다(Go도 버린다).
   - 소수는 자릿수 제한 없이 읽는다(2026-12-01, F-246). `0.d1...dn` 단위의 나노초를 끝자리부터
     `f = (d * nanos + f) / 10`으로 접어 정확한 바닥값을 낸다. 전에는 `h` 13자리 · `m` 11자리까지 읽고 버려 끝자리가 1
     ns 작을 수 있었다.
3. `time.sleep(d Duration)`은 단조 시계로 `d`만큼 잔다. 음수 · 0은 바로 돌아온다. 잠들기는 실패할 일이 없으므로 오류는
   없다(`os.sleep`의 `!void`와 다르다). 100 ms씩 잠드는 반복이라 호스트의 `cl_vm_interrupt`에 멈춘다(`os.input`의 poll과
   같은 간격). `os.sleep`은 그대로 둔다.
4. `time`은 `os`를 쓰지 않는다. 임베딩의 모듈 허용 표에서 `time`만 연 스크립트가 `os`를 끌어오지 않도록 네이티브
   `sleep_ns_`(`std.Io.sleep`)를 따로 둔다.

## error set (2026-11-30)

`project_error_sets.md`의 사양 15 · 16에 따라 결과를 돌려주는 공개 함수 모두를 닫힌 집합으로 바꿨다. 이름은 그대로다.

1. 집합은 함수의 무리마다 하나이고, 실패할 수 있는 이름만 담는다. 하나의 `time.Error`(일곱 이름)로 묶으면 `time.date`의
   `switch`가 `Conflict`까지 다뤄야 한다.
   - `RangeError` {Range}: 생성자 · 산술 · 오프셋(`date`, `datetime`, `unix`, `add*`, `at`, `to_offset`, `replace_*`,
     `Disambiguation` 없는 `Zone.datetime`).
   - `FormatError` {Format}: `format(fmt)`.
   - `ParseError` {Syntax, Range}: `parse`, `parse_date`, `parse_duration`, `parse_offset`. `parse_format`은
     `(ParseError || FormatError)`다.
   - `ZoneError` {NotFound, Syntax}: `zone`, `local`, `zone_from_tzif`, `zone_from_posix`. `local`은 전처럼 모두
     `NotFound`로 돌려주고, `zone_from_*`는 `Syntax`만 낸다. 영역(시간대 얻기)을 하나로 묶는 편을 골랐다.
   - `DisambiguationError` {Ambiguous, Skipped}: `Disambiguation`을 받는 `Zone.datetime`은
     `(RangeError || DisambiguationError)`다.
   - `ZonedParseError` {Syntax, Range, NotFound, Conflict}: `parse_zoned`.
2. `RangeError` ⊆ `ParseError`다. 그래서 파싱 뒤 산술을 하는 사용자 함수가 `time.ParseError` 하나로 둘 다 `!`로 넘긴다.
3. `.compatible`은 `Ambiguous` · `Skipped`를 내지 않는다. 그 경로(`replace_zone`, `add_days` 등, 인자 여섯의
   `Zone.datetime`, `Date.at(…, zone)`)는 비공개 `Zone.at_compatible`을 거쳐 `RangeError`로 둔다.
4. TZif · POSIX 규칙의 비공개 파서는 `Scan.digits`를 같이 쓰므로 `ParseError`다. 공개 함수에서 `!else`를 써서 `Syntax`로
   바꾼다(`Range`는 그 경로에서 나지 않는다).
5. 네이티브(`time.zig`)는 결과를 돌려주지 않는다. `random` · `math` · `test` · `path`에는 결과를 돌려주는 공개 함수가
   없다(`test`의 단언은 panic한다).
