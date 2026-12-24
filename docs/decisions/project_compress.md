# compress 모듈

2026-12-07. API 빈틈 검토 2순위의 `compress`다. 지금까지 압축 풀기는 `http` 안에만 있었다.

## 비교

| | gzip | zlib · deflate | zstd · xz | 스트리밍 |
| --- | --- | --- | --- | --- |
| Python | `gzip.compress` · `decompress`, `gzip.open` | `zlib.compress` · `decompress(wbits)` | `lzma`, zstd는 3.14 `compression.zstd` | 파일 객체 |
| Node | `zlib.gzipSync` · `gunzipSync` | `deflateSync` · `inflateSync` · `*RawSync` | `zstdCompressSync`(22+) | stream |
| Bun | `Bun.gzipSync` · `gunzipSync` | `deflateSync` · `inflateSync` | `zstdCompressSync` | |
| Go | `compress/gzip` Reader · Writer | `compress/zlib` · `flate` | 없음(외부) | io.Reader |
| Rust | `flate2` | `flate2` | `zstd` · `xz2` crate | Read · Write |
| Zig std | `flate`(gzip 컨테이너) 양방향 | 양방향 | 풀기만 | Reader · Writer |

## 결정

- 메모리 안에서 한 번에 처리한다. 가장 흔한 짝인 `gzip` · `gunzip`과, 형식을 받는 `pack` · `unpack`을 둔다. 스크립트의
  압축 파일은 메모리에 들어간다. 줄 단위 스트리밍(`.gz` 로그를 줄씩)은 `io.Reader` 어댑터가 생길 때 본다.
- `unpack(data)`는 `file` 명령처럼 매직 바이트로 형식을 찾는다. raw deflate는 표시가 없어 찾지 않는다.
- 풀기에 1 GiB 한도(`DefaultLimit`)를 둔다. 작은 파일이 메모리를 다 먹는 압축 폭탄을 오류로 만들기 위해서다. 한도는
  인자로 바꾼다.
- zstd와 xz 쓰기는 Zig std에 없어 panic한다. 이름은 Python과 Node의 `gzip` · `gunzip`을 따른다.

## Zig std의 빈틈을 커널이 메운다

리뷰(2026-12-07)에서 Zig 0.17.1 디코더가 여러 검사를 빠뜨린 것이 드러났다. 커널(`src/std/compress.zig`)이 이를 메운다.

- Zig는 gzip의 CRC32와 길이, zlib의 Adler32를 읽기만 하고 비교하지 않는다. 커널은 멤버마다 풀린 바이트로 다시 계산해
  비교한다. 비트 하나를 뒤집은 5600여 경우 중 조용히 다른 내용을 내던 3800건이 모두 `Corrupt`가 됐다.
- xz는 블록 하나를 통째로 내부 버퍼에 풀어 출력 한도를 보지 않는다(3 GiB 폭탄에 RSS 9 GB). 커널은 한도의 두 배 + 1
  MiB에서 실패하는 allocator를 넘기고, 그 실패를 `TooBig`으로 바꾼다(같은 폭탄에 70 MB).
- xz는 블록 뒤 check 안에서 입력이 끝나도 `EndOfStream`이라, 잘린 파일이 성공했다. 커널은 스트림의 끝(index · footer)에
  닿았는지 본다. 이어 붙인 스트림과 4바이트 0 패딩도 `xz -d`처럼 읽는다.
- zstd는 기본 창 8 MiB를 넘는 프레임(`--long`, `--ultra`)을 128 MiB 창으로 다시 푼다(`zstd` 명령의 기본 상한).
- gzip 뒤의 0 바이트(테이프 블록 패딩)는 `gzip -d`처럼 넘긴다.

남는 제약이 둘 있다. zstd와 xz의 내용 체크섬은 Zig std가 아직 비교하지 않는다(TODO). lzma-alone(`.lzma`)과 BCJ
필터(`xz --x86`)는 `Corrupt`가 된다.

결과는 커널이 `[]byte`로 바로 만든다. `str`을 거치던 복사 하나와 0 채우기를 없앴다.
