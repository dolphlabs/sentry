// Zero-dependency Sentry Envelope API SDK for slang and zokor.

import "crypto";
import "encoding";
import "httpc";
import "json";
import "strings";
import "time";

pub let DEFAULT_TIMEOUT_NS = 5000000000;
let SDK_NAME = "slang-sentry";
let SDK_VERSION = "0.1.0";

pub gc struct ParsedDsn {
    scheme: str,
    public_key: str,
    host: str,
    project_id: str,
    envelope_url: str,
}

pub gc struct Client {
    http: httpc.Client,
    dsn: ParsedDsn,
    environment: str,
    release: str,
    timeout_ns: int,
    ca_path: str,
}

pub gc struct Breadcrumb {
    category: str,
    message: str,
    level: str,
    timestamp: int,
}

pub gc struct Event {
    event_id: str,
    level: str, // "fatal", "error", "warning", "info", "debug"
    message: str,
    exception_type: str,
    exception_value: str,
    transaction: str,
    user_id: str,
    tags: map[str]str,
    extra: map[str]str,
    breadcrumbs: [Breadcrumb],
}

pub fn parse_dsn(raw: str) -> result[ParsedDsn, str] {
    let sep = strings.find(raw, "://");
    if sep <= 0 {
        return err("sentry dsn: missing scheme");
    }
    let scheme = strings.slice(raw, 0, sep);
    let rest = strings.slice(raw, sep + 3, len(raw));
    let at = strings.find(rest, "@");
    if at <= 0 {
        return err("sentry dsn: missing public key");
    }
    let pub_key = strings.slice(rest, 0, at);
    let host_path = strings.slice(rest, at + 1, len(rest));
    let slash = strings.find(host_path, "/");
    if slash <= 0 || slash + 1 >= len(host_path) {
        return err("sentry dsn: missing project id");
    }
    let host = strings.slice(host_path, 0, slash);
    let project_id = strings.trim(strings.slice(host_path, slash + 1, len(host_path)));
    if strings.has_suffix(project_id, "/") {
        project_id = strings.slice(project_id, 0, len(project_id) - 1);
    }
    let env_url = scheme + "://" + host + "/api/" + project_id + "/envelope/";
    return ok(ParsedDsn {
        scheme: scheme,
        public_key: pub_key,
        host: host,
        project_id: project_id,
        envelope_url: env_url,
    });
}

pub fn new_client(dsn: str, environment: str, release: str) -> result[Client, str] {
    guard let parsed = parse_dsn(dsn) else |e| { return err(e); }
    return ok(Client {
        http: httpc.new_client(),
        dsn: parsed,
        environment: environment,
        release: release,
        timeout_ns: DEFAULT_TIMEOUT_NS,
        ca_path: "",
    });
}

pub fn close(c: Client) {
    httpc.close_idle(c.http);
}

pub fn new_event_id() -> str {
    if let b = crypto.rand(16) {
        return encoding.hex_encode(b);
    }
    return "00000000000000000000000000000001";
}

fn encode_str_map(m: map[str]str) -> str {
    let out = "{";
    let first = true;
    for k, v in m {
        if !first { out = out + ","; }
        first = false;
        out = out + json.encode(k) + ":" + json.encode(v);
    }
    return out + "}";
}

pub fn capture_event(c: Client, ev: Event) -> result[str, str] {
    let eid = ev.event_id;
    if len(eid) == 0 { eid = new_event_id(); }
    let lvl = ev.level;
    if len(lvl) == 0 { lvl = "error"; }
    let now_sec = time.wall() / 1000000000;

    let body = "{\"event_id\":" + json.encode(eid) +
        ",\"timestamp\":" + to_str(now_sec) +
        ",\"platform\":\"other\"" +
        ",\"level\":" + json.encode(lvl) +
        ",\"sdk\":{\"name\":" + json.encode(SDK_NAME) + ",\"version\":" + json.encode(SDK_VERSION) + "}";
    if len(c.environment) > 0 {
        body = body + ",\"environment\":" + json.encode(c.environment);
    }
    if len(c.release) > 0 {
        body = body + ",\"release\":" + json.encode(c.release);
    }
    if len(ev.transaction) > 0 {
        body = body + ",\"transaction\":" + json.encode(ev.transaction);
    }
    if len(ev.message) > 0 {
        body = body + ",\"message\":{\"formatted\":" + json.encode(ev.message) + "}";
    }
    if len(ev.exception_type) > 0 || len(ev.exception_value) > 0 {
        let etype = ev.exception_type;
        if len(etype) == 0 { etype = "Error"; }
        body = body + ",\"exception\":{\"values\":[{\"type\":" + json.encode(etype) +
            ",\"value\":" + json.encode(ev.exception_value) + "}]}";
    }
    if len(ev.user_id) > 0 {
        body = body + ",\"user\":{\"id\":" + json.encode(ev.user_id) + "}";
    }
    if len(ev.tags) > 0 {
        body = body + ",\"tags\":" + encode_str_map(ev.tags);
    }
    if len(ev.extra) > 0 {
        body = body + ",\"extra\":" + encode_str_map(ev.extra);
    }
    if len(ev.breadcrumbs) > 0 {
        let bc = "[";
        for i in 0..len(ev.breadcrumbs) {
            if i > 0 { bc = bc + ","; }
            let b = ev.breadcrumbs[i];
            bc = bc + "{\"category\":" + json.encode(b.category) +
                ",\"message\":" + json.encode(b.message) +
                ",\"level\":" + json.encode(b.level) +
                ",\"timestamp\":" + to_str(b.timestamp) + "}";
        }
        bc = bc + "]";
        body = body + ",\"breadcrumbs\":{\"values\":" + bc + "}";
    }
    body = body + "}";

    let env_hdr = "{\"event_id\":" + json.encode(eid) + ",\"dsn\":" +
        json.encode(c.dsn.scheme + "://" + c.dsn.public_key + "@" + c.dsn.host + "/" + c.dsn.project_id) + "}";
    let item_hdr = "{\"type\":\"event\",\"length\":" + to_str(len(body)) + "}";
    let envelope = env_hdr + "\n" + item_hdr + "\n" + body + "\n";

    let auth = "Sentry sentry_version=7, sentry_key=" + c.dsn.public_key +
        ", sentry_client=" + SDK_NAME + "/" + SDK_VERSION;
    let req = httpc.new_request("POST", c.dsn.envelope_url);
    req.headers = {
        "x-sentry-auth": auth,
        "content-type": "application/x-sentry-envelope",
    };
    req.body = to_bytes(envelope);
    req.ca_path = c.ca_path;

    let dl = until_of(time.mono() + c.timeout_ns);
    guard let resp = httpc.client_send(c.http, req, dl) else |e| {
        return err("sentry envelope: " + e);
    }
    if resp.status >= 200 && resp.status < 300 {
        return ok(eid);
    }
    return err("sentry HTTP " + to_str(resp.status) + ": " + to_str(resp.body));
}

pub fn capture_message(c: Client, level: str, msg: str, tags: map[str]str) -> result[str, str] {
    return capture_event(c, Event {
        event_id: "", level: level, message: msg,
        exception_type: "", exception_value: "", transaction: "", user_id: "",
        tags: tags, extra: {}, breadcrumbs: [],
    });
}

pub fn capture_exception(c: Client, kind: str, msg: str, tags: map[str]str) -> result[str, str] {
    return capture_event(c, Event {
        event_id: "", level: "error", message: "",
        exception_type: kind, exception_value: msg, transaction: "", user_id: "",
        tags: tags, extra: {}, breadcrumbs: [],
    });
}

pub fn capture_http_error(
    c: Client,
    method: str,
    path: str,
    status: int,
    err_msg: str,
    request_id: str,
) -> result[str, str] {
    return capture_event(c, Event {
        event_id: "",
        level: "error",
        message: "",
        exception_type: "HTTP" + to_str(status),
        exception_value: err_msg,
        transaction: method + " " + path,
        user_id: "",
        tags: {"http.method": method, "http.status_code": to_str(status), "request_id": request_id},
        extra: {},
        breadcrumbs: [],
    });
}
