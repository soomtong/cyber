# `.env` 읽기: `os.load_env_file` · `os.parse_env`

작성일 2027-01-01. 계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.1.

## 비교

| | API | 있는 변수 | 따옴표 | `${VAR}` | 잘못된 줄 |
| --- | --- | --- | --- | --- | --- |
| Node | `process.loadEnvFile(path)`, `util.parseEnv(text)`, `--env-file` | 덮지 않음 | `'` · `"` · `` ` ``, `"`의 `\n`, 여러 줄 | 하지 않음 | 건너뜀 |
| Bun | CLI가 `.env` · `.env.<NODE_ENV>` · `.env.local`을 저절로 읽음 | 덮지 않음 | 세 가지 | 함 | 건너뜀 |
| python-dotenv | `load_dotenv(path, override=False)`, `dotenv_values` | 덮지 않음 | `'` · `"`, `"`의 이스케이프 | 함(`interpolate=True`) | 경고하고 건너뜀 |
| Go `godotenv` | `Load` · `Overload` · `Read` · `Unmarshal` | `Load`는 덮지 않음 | `'` · `"` | 함 | 오류 |
| Rust `dotenvy` | `dotenv()` · `from_path` · `from_path_override` | 덮지 않음 | `'` · `"` | 함 | 오류 |
| Zig · Nim | std에 없음 | | | | |

## 정한 것

1. `os`에 둔다. 시작 비용은 `use os` 스크립트에서 5.5 ms → 5.6 ms(잡음 안쪽, ReleaseSafe, hyperfine 60회)라 따로 빼지
   않았다.
2. `load_env_file(path)`, `load_env_file(path, EnvFileOptions{override})`, 마지막 인자로 `&&EnvDiag`. 이미 있는
   변수는 덮지 않는다(Node · python-dotenv · dotenvy의 기본값). 반환값은 없다.
3. `parse_env(text) -> EnvError!Map[str, str]`. 같은 이름이 다시 나오면 뒤의 값이다.
4. 문법은 Node와 npm `dotenv`의 흔한 부분이다. `export ` 접두, `#` 줄 주석, 따옴표 없는 값 뒤의 ` #` 주석, 작은따옴표 ·
   backtick은 그대로, 큰따옴표는 `\n` · `\r` · `\t` · `\\` · `\"`(다른 `\`는 남김), 따옴표 값은 여러 줄, 그 안의 `\r\n`은
   `\n`, 맨 앞 BOM은 버린다. 이름은 `[A-Za-z_][A-Za-z0-9_.-]*`(npm `dotenv`가 `.` · `-`를 받는다).
   따옴표 없는 값의 `#`은 앞에 공백 · 탭이 있을 때만 주석이다(python-dotenv와 같다). Node `util.parseEnv`와 npm `dotenv`는
   첫 `#`에서 자르지만, 그러면 `URL=http://h/#top`이 잘린다. `A= # note`는 `''`다.
   값의 NUL 바이트는 `error.Syntax`다. 환경 변수는 NUL을 담지 못해 `set_env`가 조용히 잘랐다.
5. `${VAR}` 치환은 하지 않는다(Node와 같다). 값에 `$`가 든 비밀번호가 바뀌지 않는다. 필요하면 나중에 옵션으로 더한다.
6. 잘못된 줄은 건너뛰지 않고 `error.Syntax`다(dotenvy · godotenv와 같다). 1.0 전의 "구멍은 바로 오류" 원칙이다.
   `load_env_file`은 다 읽은 뒤에 설정하므로 문법 오류가 있는 파일은 아무것도 설정하지 않는다. `set_env`가 중간에
   실패하면(Windows의 32767자 넘는 값) 앞의 변수는 남는다. `Map` 순서라 어느 것인지 정해지지 않는다. `EnvDiag{msg, line}`은 `csv.Diag`의
   꼴이다.
7. 메시지에는 입력에서 확인한 이름만 넣고, 64바이트를 넘는 이름은 'a variable'로 쓴다. `=`가 없는 줄은 이름 없이 붙여 넣은 비밀값일 수 있어 그 줄의 글자를 넣지
   않는다.
8. CLI가 `.env`를 저절로 읽는 것(Bun)은 하지 않는다. 계획 7절 2번의 권고대로 명시 호출만 둔다. 스크립트가 놓인
   디렉터리의 파일이 몰래 환경을 바꾸지 않게 하려는 것이다.

## 확인

- behavior 테스트 `modules/os_env.cy`: 문법 전부, `\r\n` · BOM · 끝 줄바꿈 없음, `${}` 그대로, 오류마다 줄과 메시지,
  `load_env_file`의 기본 · `override`, 오류 파일은 아무것도 설정하지 않음, 없는 파일은 `error.NotFound`.
