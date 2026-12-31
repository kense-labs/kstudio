// K globals are thread-local. The worker installs its borrowed cancellation
// handle at startup. The owner releases it only after joining every borrower.
namespace worker_lifetime;

import sync;

var g_token = sync::CancelToken { .. };

fn bind(token: sync::CancelToken) {
    g_token = token;
}

fn cancelled() -> bool {
    return sync::cancel_token_valid(g_token) && sync::cancel_token_is_canceled(g_token);
}
