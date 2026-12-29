-- The `http_server` module with the handlers of this bench. It has the limits and the checks that the three models leave
-- out, so its distance from `fiber.cy` is what they cost. See README.md.
use common './common.cy'
use http_server

fn handle(req &http_server.Request) -> !http_server.Response:
    -- The handlers of the bench read the path only.
    return http_server.text(common.handle(common.Request{method: req.method, path: req.path, headers: {}}))

http_server.serve(common.listen()!, handle, {})!
