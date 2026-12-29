-- `http_server.serve_parallel` with the handlers of this bench, to compare with `fiber_spawn.cy`. See README.md.
use common './common.cy'
use http_server

fn handle(req &http_server.Request) -> !http_server.Response:
    -- The handlers of the bench read the path only.
    return http_server.text(common.handle(common.Request{method: req.method, path: req.path, headers: {}}))

http_server.serve_parallel(common.listen()!, handle, {})!
