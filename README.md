# sentry

Zero-dependency **Sentry Envelope API** error & panic reporting SDK for `slang` and `zokor`.

## Install

```text
pkg sentry git https://github.com/dolphlabs/sentry.git tag v0.1.0 dir src/sentry
```

## Quick start (with `zokor`)

```slang
import "sentry";

guard let sc = sentry.new_client(sentry_dsn, "production", "say@0.1.0") else |e| {
    panic(e);
}

// Report a handler error or panic with request context:
let _eid = sentry.capture_http_error(
    sc, "POST", "/v1/orders", 500, "ledger commit failed", c.request_id,
);
```
