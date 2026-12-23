-- N-178(닫힘): 끝나야 한다. 고치기 전에는 main이 `quick`을 `await`하는 동안 큐에 있던 `serve`를 그 스레드에서 실행해, `serve`는 main이 뒤에 할
-- 접속을 `accept`에서 영원히 기다렸다. 워커가 먼저 가져가면 지나갔으므로 여러 번 돈다.
use net

fn serve(l net.Listener) -> !int:
    _ = l.accept()!
    return 1

fn quick() -> int:
    return 1

for 0..3000:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    first := spawn quick()
    server := spawn serve(move l)
    _ = first.await()
    conn := net.connect('127.0.0.1', port)!
    _ = server.await()!
    conn.close()
print('done')
