import "http";
import "net";
import "strings";
import "time";

fn test_parse_dsn() {
    guard let d = parse_dsn("https://abc123@o42.ingest.sentry.io/999") else |e| { panic(e); }
    assert(d.public_key == "abc123" && d.project_id == "999", "parsed dsn fields");
    assert(d.envelope_url == "https://o42.ingest.sentry.io/api/999/envelope/", "envelope url");
    if let _bad = parse_dsn("not-a-dsn") {
        panic("expected invalid dsn error");
    }
}

fn mock_sentry_server(lfd: i32, count: int, done: chan[bool]) {
    let dl = until_of(time.mono() + 5000000000);
    for _i in 0..count {
        guard let cfd = net.accept(lfd) else { break; }
        let buf = b"";
        while true {
            guard let chunk = net.recv_until(cfd, 16384, dl) else { break; }
            if len(chunk) == 0 { break; }
            buf = buf + chunk;
            if strings.contains(to_str(buf), "\r\n\r\n") {
                if let req = http.parse(buf) {
                    let status = 200 as i32;
                    let auth = http.header_or(req, "x-sentry-auth", "");
                    let body_s = to_str(req.body);
                    if !strings.contains(auth, "sentry_key=pub_key_1") {
                        status = 403 as i32;
                    } else if req.path != "/api/42/envelope/" {
                        status = 404 as i32;
                    } else if !strings.contains(body_s, "\"type\":\"event\"") {
                        status = 400 as i32;
                    }
                    let resp = http.Response {
                        status: status, status_text: "OK", content_type: "application/json",
                        location: "", body: b"{\"id\":\"ok\"}", extra: [],
                    };
                    let _w = net.send_until(cfd, http.serialize(resp), dl);
                    break;
                }
            }
        }
        net.close(cfd);
    }
    chan_send(done, true);
}

fn test_sentry_envelope_roundtrip() {
    guard let lfd = net.listen(0) else |e| { panic(e); }
    guard let port = net.port(lfd) else |e| { panic(e); }
    let done: chan[bool] = make_chan(1);
    spawn mock_sentry_server(lfd, 2, done);

    let dsn = "http://pub_key_1@127.0.0.1:" + to_str(port) + "/42";
    guard let c = new_client(dsn, "production", "say@0.1.0") else |e| { panic(e); }

    guard let eid1 = capture_message(c, "warning", "slow query", {"service": "ledger"}) else |e| {
        panic("capture_message: " + e);
    }
    assert(len(eid1) == 32, "event id length");

    guard let eid2 = capture_http_error(c, "POST", "/v1/orders", 500, "db timeout", "req-9") else |e| {
        panic("capture_http_error: " + e);
    }
    assert(len(eid2) == 32, "http error event id");

    close(c);
    let _d = chan_recv(done);
    net.close(lfd);
}
