// Ghost Catalog: SOM-DOC-11119 | somacomarchy.rex | SoMaCoSF
// (v0.3.0 Settings seat — server.tailscale.* verbs + the config
// read: SOM-DOC-11122)
// (v0.4.0 resume surface — the `resume` subcommand and the
// redaction shaping it shares with bin/rex-probe: SOM-DOC-11140)
// rex-bridge: the somacomarchy.rex panel's socket transport to the
// Rex server.
//
// v0.1.0 drove the server by shelling to the `rex` CLI for every
// call. This bridge speaks the server's own wire protocol instead —
// rex.control.v1, a WebSocket over the server's unix socket
// (/run/user/<uid>/rex/server.sock), discovered from the box (the
// CLI is the reference implementation; BUILD-NOTE-V020.md records
// how the framing was pinned down):
//
//   1. HTTP upgrade: GET /api/control, Sec-WebSocket-Protocol:
//      rex.control.v1.
//   2. Client hello (text frame):
//      {"type":"hello","client":{"kind":"cli","platform":"linux",
//       "name":"rex-bridge","version":"0.2.0"},"api_revision":31}
//   3. Server welcome: {"type":"welcome","protocol":
//      "rex.control.v1","client":{"id":...},"api_revision":31,...}
//   4. Requests: {"type":"request","id":"control-N","method":M,
//      "payload":{...}} — the arguments ride in "payload".
//   5. Responses: {"type":"response","id":N,"payload":{...}} or
//      {"type":"response","id":N,"error":{"code","message",
//      "status"}}. Events ({"type":"event",...}) interleave freely
//      once attached and are skipped while awaiting a response.
//   6. Session-scoped methods require the connection to attach
//      first (session.attach with the same session_id), or the
//      server answers 409 "stream is not attached". The bridge
//      attaches transparently whenever a payload carries a
//      session_id.
//
// Usage:
//   rex-bridge call <method> [payload-json]
//       One connection, one call. Prints exactly one JSON object:
//         {"ok":true,"payload":<reply payload>}
//         {"ok":false,"error":"<code>: <message>","code":...,
//          "status":...}            (the server answered and refused)
//       Exit 0 when the server answered (either way), 3 on a
//       transport failure (no server, no socket, broken pipe),
//       2 on bad usage. Transport failures print
//       {"ok":false,"transport":true,"error":...} so callers can
//       tell "server said no" from "never reached the server" and
//       fall back to the CLI only for the latter.
//   rex-bridge ping
//       server.version over the socket: {"ok":true,"via":"socket",
//       "payload":{...}} or the transport object above.
//   rex-bridge config
//       The generic server-config read (v0.3.0): server.status +
//       server.whoami over ONE connection, printed as
//       {"ok":true,"via":"socket","config":{"status":{...},
//       "whoami":{...}}}. The Settings seat's fields all live in
//       these two replies (tailscale, pairing, listeners, config
//       generation/hash, host identity); the probe reads the same
//       pair through `call`. The server.tailscale.* verbs
//       (enable/login/disable) ride `call` like every other
//       method — they are local-only methods, and this socket is
//       the local path the server accepts them on.
//   rex-bridge resume <session_id> <block_id>
//       The program-resume read (v0.4.0): block.method
//       program_resume_records (OSC 7577) for one terminal block
//       over one connection, printed REDACTED as
//       {"ok":true,"via":"socket","resume":{...}}. Resume
//       commands and environment values can hold secrets (the
//       server's own schema says so: "don't log it"), so the
//       shaping below masks token-like arguments and secret-flag
//       values, drops reported_command (only whether it differs
//       is reported), and reduces env to variable NAMES. The
//       raw records never leave this subcommand; bin/rex-probe
//       applies the identical shaping to its own reads.
//
// The server exits when empty (exit_empty), so the socket may be
// absent on a quiet machine. Like the CLI (its --autostart
// default), the bridge then triggers the autostart exactly once —
// by making one CLI call — and retries the socket. That is the
// only CLI use in the bridge, and REX_NO_AUTOSTART=1 disables it.
// REX_SOCKET overrides the socket path (tests use it).

mod json;
mod ws;

use json::Json;
use std::collections::HashSet;
use std::io::Write;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// The control-protocol revision this bridge speaks — the same
/// revision Rex 1.0.1 reports in server.version (api_revision 31),
/// stated in the hello like the CLI states its own.
const API_REVISION: u32 = 31;
const BRIDGE_VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Debug)]
pub enum CallError {
    /// The server answered with an error envelope.
    Api { code: String, message: String, status: Option<f64> },
    /// The call never reached a server answer.
    Transport(String),
}

impl std::fmt::Display for CallError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CallError::Api { code, message, .. } => write!(f, "{}: {}", code, message),
            CallError::Transport(msg) => write!(f, "transport: {}", msg),
        }
    }
}

pub struct Bridge {
    ws: ws::WsClient,
    next_id: u64,
    attached: HashSet<String>,
    pub client_id: String,
}

impl Bridge {
    pub fn connect(socket_path: &str) -> Result<Bridge, CallError> {
        let mut client = ws::WsClient::connect(socket_path, "/api/control", "rex.control.v1")
            .map_err(|e| CallError::Transport(e.to_string()))?;
        let hello = Json::obj(vec![
            ("type", Json::Str("hello".into())),
            (
                "client",
                Json::obj(vec![
                    ("kind", Json::Str("cli".into())),
                    ("platform", Json::Str("linux".into())),
                    ("name", Json::Str("rex-bridge".into())),
                    ("version", Json::Str(BRIDGE_VERSION.into())),
                ]),
            ),
            ("api_revision", Json::Num(API_REVISION as f64)),
        ]);
        client
            .send_text(&hello.to_string())
            .map_err(|e| CallError::Transport(e.to_string()))?;
        // The first server message is the welcome.
        let raw = client
            .recv_message()
            .map_err(|e| CallError::Transport(e.to_string()))?;
        let text = String::from_utf8(raw)
            .map_err(|_| CallError::Transport("welcome was not UTF-8".into()))?;
        let welcome = Json::parse(&text)
            .map_err(|e| CallError::Transport(format!("welcome unparseable: {}", e)))?;
        if welcome.get("type").and_then(|t| t.as_str()) != Some("welcome") {
            return Err(CallError::Transport(format!(
                "expected welcome, got: {}",
                text.chars().take(120).collect::<String>()
            )));
        }
        let client_id = welcome
            .get("client")
            .and_then(|c| c.get("id"))
            .and_then(|i| i.as_str())
            .unwrap_or("")
            .to_string();
        Ok(Bridge { ws: client, next_id: 0, attached: HashSet::new(), client_id })
    }

    /// One request/response round trip. Attaches first when the
    /// payload names a session this connection has not attached.
    pub fn call(&mut self, method: &str, payload: Json) -> Result<Json, CallError> {
        if method != "session.attach" {
            if let Some(sid) = payload
                .get("session_id")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string())
            {
                if !self.attached.contains(&sid) {
                    self.request(
                        "session.attach",
                        Json::obj(vec![("session_id", Json::Str(sid.clone()))]),
                    )?;
                    self.attached.insert(sid);
                }
            }
        }
        let reply = self.request(method, payload)?;
        if method == "session.attach" {
            // An explicit attach counts for later calls too.
            if let Some(sid) = reply
                .get("view")
                .and_then(|v| v.get("session_id"))
                .and_then(|v| v.as_str())
            {
                self.attached.insert(sid.to_string());
            }
        }
        Ok(reply)
    }

    fn request(&mut self, method: &str, payload: Json) -> Result<Json, CallError> {
        self.next_id += 1;
        let id = format!("control-{}", self.next_id);
        let envelope = Json::obj(vec![
            ("type", Json::Str("request".into())),
            ("id", Json::Str(id.clone())),
            ("method", Json::Str(method.into())),
            ("payload", payload),
        ]);
        self.ws
            .send_text(&envelope.to_string())
            .map_err(|e| CallError::Transport(e.to_string()))?;
        loop {
            let raw = self
                .ws
                .recv_message()
                .map_err(|e| CallError::Transport(e.to_string()))?;
            let text = String::from_utf8(raw)
                .map_err(|_| CallError::Transport("reply was not UTF-8".into()))?;
            let msg = Json::parse(&text)
                .map_err(|e| CallError::Transport(format!("reply unparseable: {}", e)))?;
            match msg.get("type").and_then(|t| t.as_str()) {
                Some("response") => {
                    if msg.get("id").and_then(|i| i.as_str()) != Some(id.as_str()) {
                        continue; // a response to some other request
                    }
                    if let Some(err) = msg.get("error") {
                        let code = err
                            .get("code")
                            .and_then(|c| c.as_str())
                            .unwrap_or("error")
                            .to_string();
                        let message = err
                            .get("message")
                            .and_then(|m| m.as_str())
                            .unwrap_or("the server refused the call")
                            .to_string();
                        let status = err.get("status").and_then(|s| match s {
                            Json::Num(n) => Some(*n),
                            _ => None,
                        });
                        return Err(CallError::Api { code, message, status });
                    }
                    return Ok(msg.get("payload").cloned().unwrap_or(Json::Null));
                }
                _ => continue, // events and anything else: not ours
            }
        }
    }
}

/// The generic server-config read: server.status + server.whoami
/// over the one open connection, merged into a single object.
/// Every Settings-seat field is derived from these two replies —
/// nothing about the server's connection config lives anywhere
/// else in its API.
pub fn read_config(bridge: &mut Bridge) -> Result<Json, CallError> {
    let status = bridge.call("server.status", Json::obj(vec![]))?;
    let whoami = bridge.call("server.whoami", Json::obj(vec![]))?;
    Ok(Json::obj(vec![("status", status), ("whoami", whoami)]))
}

/// The mask that replaces a secret-bearing value in every shaped
/// resume record. Shape is shown, never the value (the binding
/// redaction rule, SOM-DOC-11140). bin/rex-probe's
/// shape_resume_records implements the identical rule.
pub const MASK: &str = "•••";

/// A flag whose VALUE is a secret: --token, --api-key, --password,
/// --auth-token, --client-secret, ... The name is compared without
/// its leading dashes and lowercased.
fn is_secret_flag(flag: &str) -> bool {
    let name = flag.trim_start_matches('-').to_ascii_lowercase();
    if name.is_empty() || !flag.starts_with('-') {
        return false;
    }
    name == "key"
        || name.contains("token")
        || name.contains("secret")
        || name.contains("passw")
        || name.contains("auth")
        || name.contains("credential")
        || name.contains("api-key")
        || name.contains("api_key")
        || name.ends_with("-key")
        || name.ends_with("_key")
}

/// An argument that is itself an opaque credential: a long
/// single-token run of the credential alphabet with both letters
/// and digits, or a well-known provider prefix at any length.
fn looks_like_token(arg: &str) -> bool {
    for prefix in ["sk-", "ghp_", "gho_", "github_pat_", "AKIA", "xoxb-", "xoxp-"] {
        if arg.starts_with(prefix) && arg.len() >= 8 {
            return true;
        }
    }
    if arg.len() < 20 {
        return false;
    }
    if !arg
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-' || c == '.')
    {
        return false;
    }
    arg.chars().any(|c| c.is_ascii_digit()) && arg.chars().any(|c| c.is_ascii_alphabetic())
}

/// Redact one resume command's argument list. The program itself
/// (element 0) is never masked — the schema says to show it to
/// name the record. Returns the redacted list and whether
/// anything was masked.
fn redact_command(command: &[String]) -> (Vec<String>, bool) {
    let mut out: Vec<String> = Vec::with_capacity(command.len());
    let mut masked_any = false;
    let mut prev_secret_flag = false;
    for (i, arg) in command.iter().enumerate() {
        if i == 0 {
            out.push(arg.clone());
            prev_secret_flag = is_secret_flag(arg) && !arg.contains('=');
            continue;
        }
        let mut masked = false;
        if prev_secret_flag {
            masked = true;
        } else if let Some(eq) = arg.find('=') {
            // A KEY=value argument: mask the value when the KEY
            // names a secret (--api-key=..., AWS_SECRET=...).
            let (key, _) = arg.split_at(eq);
            if is_secret_flag(key) {
                out.push(format!("{}={}", key, MASK));
                masked_any = true;
                prev_secret_flag = false;
                continue;
            }
        }
        if !masked && looks_like_token(arg) {
            masked = true;
        }
        if masked {
            out.push(MASK.to_string());
            masked_any = true;
        } else {
            out.push(arg.clone());
        }
        prev_secret_flag = is_secret_flag(arg) && !arg.contains('=');
    }
    (out, masked_any)
}

fn str_field(value: &Json, key: &str) -> Json {
    match value.get(key) {
        Some(Json::Str(s)) => Json::Str(s.clone()),
        _ => Json::Null,
    }
}

fn bool_field(value: &Json, key: &str) -> bool {
    matches!(value.get(key), Some(Json::Bool(true)))
}

fn str_list(value: Option<&Json>) -> Vec<String> {
    match value {
        Some(Json::Arr(items)) => items
            .iter()
            .filter_map(|item| item.as_str().map(|s| s.to_string()))
            .collect(),
        _ => Vec::new(),
    }
}

/// Shape one program_resume_records reply into the panel's
/// redacted read model:
///
///   {"records": [{"program", "cwd", "chosen", "trusted", "rule",
///                  "untrusted_reason", "source", "reported_at",
///                  "owner": {"pid", "name"},
///                  "command": [redacted...], "command_masked": bool,
///                  "reported_differs": bool,
///                  "env_names": [...], "env_count": int}],
///    "count": int, "chosen_index": int|null}
///
/// reported_command is NEVER carried — only whether it differs
/// from command (the server's schema: "It can hold a secret, so
/// don't log it"). env values are dropped; only the variable
/// names a restart would set are listed.
pub fn shape_resume_records(reply: &Json) -> Json {
    let empty: Vec<Json> = Vec::new();
    let records_in = match reply.get("records") {
        Some(Json::Arr(items)) => items,
        _ => &empty,
    };
    let mut records: Vec<Json> = Vec::with_capacity(records_in.len());
    let mut chosen_index: Option<f64> = None;
    for (i, rec) in records_in.iter().enumerate() {
        let command = str_list(rec.get("command"));
        let (redacted, masked_any) = redact_command(&command);
        let reported = str_list(rec.get("reported_command"));
        let reported_differs = rec.get("reported_command").is_some()
            && reported != command;
        let env_names: Vec<String> = str_list(rec.get("env"))
            .iter()
            .map(|entry| {
                entry
                    .split_once('=')
                    .map(|(name, _)| name.to_string())
                    .unwrap_or_else(|| entry.clone())
            })
            .collect();
        let env_count = env_names.len();
        let owner = rec.get("owner").cloned().unwrap_or(Json::Null);
        let owner_shaped = Json::obj(vec![
            (
                "pid",
                match owner.get("pid") {
                    Some(Json::Num(n)) => Json::Num(*n),
                    _ => Json::Null,
                },
            ),
            ("name", str_field(&owner, "name")),
        ]);
        if bool_field(rec, "chosen") && chosen_index.is_none() {
            chosen_index = Some(i as f64);
        }
        records.push(Json::obj(vec![
            ("program", str_field(rec, "program")),
            ("cwd", str_field(rec, "cwd")),
            ("chosen", Json::Bool(bool_field(rec, "chosen"))),
            ("trusted", Json::Bool(bool_field(rec, "trusted"))),
            ("rule", str_field(rec, "rule")),
            ("untrusted_reason", str_field(rec, "untrusted_reason")),
            ("source", str_field(rec, "source")),
            ("reported_at", str_field(rec, "reported_at")),
            ("owner", owner_shaped),
            (
                "command",
                Json::Arr(
                    redacted
                        .into_iter()
                        .map(Json::Str)
                        .collect::<Vec<Json>>(),
                ),
            ),
            ("command_masked", Json::Bool(masked_any)),
            ("reported_differs", Json::Bool(reported_differs)),
            (
                "env_names",
                Json::Arr(
                    env_names
                        .into_iter()
                        .map(Json::Str)
                        .collect::<Vec<Json>>(),
                ),
            ),
            ("env_count", Json::Num(env_count as f64)),
        ]));
    }
    let count = records.len();
    Json::obj(vec![
        ("records", Json::Arr(records)),
        ("count", Json::Num(count as f64)),
        (
            "chosen_index",
            match chosen_index {
                Some(n) => Json::Num(n),
                None => Json::Null,
            },
        ),
    ])
}

/// The resume read: program_resume_records for one terminal
/// block over the open connection (the bridge attaches first —
/// the payload carries the session_id), shaped redacted.
pub fn read_resume(
    bridge: &mut Bridge,
    session_id: &str,
    block_id: &str,
) -> Result<Json, CallError> {
    let reply = bridge.call(
        "block.method",
        Json::obj(vec![
            ("session_id", Json::Str(session_id.to_string())),
            ("block_id", Json::Str(block_id.to_string())),
            (
                "method",
                Json::Str("program_resume_records".to_string()),
            ),
            ("args", Json::obj(vec![])),
        ]),
    )?;
    Ok(shape_resume_records(&reply))
}

pub fn socket_path() -> String {
    if let Ok(path) = std::env::var("REX_SOCKET") {
        if !path.is_empty() {
            return path;
        }
    }
    if let Ok(dir) = std::env::var("XDG_RUNTIME_DIR") {
        if !dir.is_empty() {
            return format!("{}/rex/server.sock", dir);
        }
    }
    let uid = std::fs::read_to_string("/proc/self/loginuid")
        .ok()
        .and_then(|s| s.trim().parse::<u32>().ok())
        .unwrap_or(1000);
    format!("/run/user/{}/rex/server.sock", uid)
}

fn autostart_enabled() -> bool {
    std::env::var("REX_NO_AUTOSTART").is_err()
}

/// Connect, triggering the server's autostart once (via one CLI
/// call, exactly the CLI's own --autostart route) when the socket
/// is absent and autostart is allowed.
pub fn connect_with_autostart() -> Result<Bridge, CallError> {
    let path = socket_path();
    match Bridge::connect(&path) {
        Ok(bridge) => Ok(bridge),
        Err(first_err) => {
            if !autostart_enabled() {
                return Err(first_err);
            }
            trigger_autostart();
            let deadline = Instant::now() + Duration::from_secs(10);
            loop {
                match Bridge::connect(&path) {
                    Ok(bridge) => return Ok(bridge),
                    Err(err) => {
                        if Instant::now() >= deadline {
                            return Err(err);
                        }
                        std::thread::sleep(Duration::from_millis(200));
                        let _ = err;
                    }
                }
            }
        }
    }
}

fn trigger_autostart() {
    // The CLI starts a missing local server by default; one
    // version call is the smallest poke that does it. Output is
    // discarded — the socket retry is the verdict.
    let rex = std::env::var("REX_CLI").unwrap_or_else(|_| "rex".to_string());
    if let Ok(mut child) = Command::new(&rex)
        .args(["api", "call", "server.version"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            match child.try_wait() {
                Ok(Some(_)) => break,
                Ok(None) => {
                    if Instant::now() >= deadline {
                        let _ = child.kill();
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(100));
                }
                Err(_) => break,
            }
        }
    }
}

fn print_json(value: &Json) {
    let mut stdout = std::io::stdout().lock();
    let _ = writeln!(stdout, "{}", value);
}

fn transport_object(err: &CallError) -> Json {
    Json::obj(vec![
        ("ok", Json::Bool(false)),
        ("transport", Json::Bool(true)),
        ("error", Json::Str(err.to_string())),
    ])
}

fn run() -> i32 {
    let argv: Vec<String> = std::env::args().collect();
    let args = &argv[1..];
    if args.is_empty() {
        eprintln!("usage: rex-bridge call <method> [payload-json] | rex-bridge ping | rex-bridge config | rex-bridge resume <session_id> <block_id>");
        return 2;
    }
    match args[0].as_str() {
        "resume" => {
            if args.len() < 3 {
                eprintln!("usage: rex-bridge resume <session_id> <block_id>");
                return 2;
            }
            match connect_with_autostart() {
                Ok(mut bridge) => match read_resume(&mut bridge, &args[1], &args[2]) {
                    Ok(resume) => {
                        print_json(&Json::obj(vec![
                            ("ok", Json::Bool(true)),
                            ("via", Json::Str("socket".into())),
                            ("resume", resume),
                        ]));
                        0
                    }
                    Err(CallError::Api { code, message, status }) => {
                        let mut pairs = vec![
                            ("ok", Json::Bool(false)),
                            ("error", Json::Str(format!("{}: {}", code, message))),
                            ("code", Json::Str(code)),
                        ];
                        if let Some(status) = status {
                            pairs.push(("status", Json::Num(status)));
                        }
                        print_json(&Json::obj(pairs));
                        0
                    }
                    Err(err @ CallError::Transport(_)) => {
                        print_json(&transport_object(&err));
                        3
                    }
                },
                Err(err) => {
                    print_json(&transport_object(&err));
                    3
                }
            }
        }
        "config" => match connect_with_autostart() {
            Ok(mut bridge) => match read_config(&mut bridge) {
                Ok(config) => {
                    print_json(&Json::obj(vec![
                        ("ok", Json::Bool(true)),
                        ("via", Json::Str("socket".into())),
                        ("config", config),
                    ]));
                    0
                }
                Err(CallError::Api { code, message, status }) => {
                    let mut pairs = vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str(format!("{}: {}", code, message))),
                        ("code", Json::Str(code)),
                    ];
                    if let Some(status) = status {
                        pairs.push(("status", Json::Num(status)));
                    }
                    print_json(&Json::obj(pairs));
                    0
                }
                Err(err @ CallError::Transport(_)) => {
                    print_json(&transport_object(&err));
                    3
                }
            },
            Err(err) => {
                print_json(&transport_object(&err));
                3
            }
        },
        "ping" => match connect_with_autostart() {
            Ok(mut bridge) => match bridge.call("server.version", Json::obj(vec![])) {
                Ok(payload) => {
                    print_json(&Json::obj(vec![
                        ("ok", Json::Bool(true)),
                        ("via", Json::Str("socket".into())),
                        ("payload", payload),
                    ]));
                    0
                }
                Err(err) => {
                    print_json(&transport_object(&err));
                    3
                }
            },
            Err(err) => {
                print_json(&transport_object(&err));
                3
            }
        },
        "call" => {
            if args.len() < 2 {
                eprintln!("usage: rex-bridge call <method> [payload-json]");
                return 2;
            }
            let method = args[1].as_str();
            // server.stop is refused here, before any connection:
            // the panel never stops the server (the v0.1.0 law,
            // carried into the bridge so no future caller of the
            // bridge inherits the verb either).
            if method == "server.stop" {
                print_json(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    (
                        "error",
                        Json::Str(
                            "refused: server.stop is not a bridge verb (the panel never stops the Rex server)".into(),
                        ),
                    ),
                    ("code", Json::Str("refused".into())),
                ]));
                return 0;
            }
            let payload = if args.len() >= 3 {
                match Json::parse(&args[2]) {
                    Ok(value) => value,
                    Err(err) => {
                        eprintln!("bad payload json: {}", err);
                        return 2;
                    }
                }
            } else {
                Json::obj(vec![])
            };
            match connect_with_autostart() {
                Ok(mut bridge) => match bridge.call(method, payload) {
                    Ok(reply) => {
                        print_json(&Json::obj(vec![
                            ("ok", Json::Bool(true)),
                            ("payload", reply),
                        ]));
                        0
                    }
                    Err(CallError::Api { code, message, status }) => {
                        let mut pairs = vec![
                            ("ok", Json::Bool(false)),
                            ("error", Json::Str(format!("{}: {}", code, message))),
                            ("code", Json::Str(code)),
                        ];
                        if let Some(status) = status {
                            pairs.push(("status", Json::Num(status)));
                        }
                        print_json(&Json::obj(pairs));
                        0
                    }
                    Err(err @ CallError::Transport(_)) => {
                        print_json(&transport_object(&err));
                        3
                    }
                },
                Err(err) => {
                    print_json(&transport_object(&err));
                    3
                }
            }
        }
        _ => {
            eprintln!("usage: rex-bridge call <method> [payload-json] | rex-bridge ping | rex-bridge config | rex-bridge resume <session_id> <block_id>");
            2
        }
    }
}

fn main() {
    std::process::exit(run());
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::os::unix::net::UnixListener;

    // A fake Rex server: performs the WebSocket handshake, answers
    // hello with a welcome, then serves canned control replies —
    // including the attach gate (session.view refuses with 409
    // until the connection attaches), so the tests grade the
    // bridge's framing against the real protocol's shape.
    struct FakeServer {
        path: String,
        log: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
    }

    fn start_fake() -> FakeServer {
        let dir = std::env::temp_dir().join(format!(
            "rex-bridge-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("server.sock").to_string_lossy().to_string();
        let listener = UnixListener::bind(&path).unwrap();
        let log = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let log2 = log.clone();
        std::thread::spawn(move || {
            for conn in listener.incoming() {
                let stream = match conn {
                    Ok(s) => s,
                    Err(_) => continue,
                };
                let log3 = log2.clone();
                std::thread::spawn(move || serve_conn(stream, log3));
            }
        });
        FakeServer { path, log }
    }

    fn read_server_frame(stream: &mut std::os::unix::net::UnixStream) -> Option<String> {
        let mut hdr = [0u8; 2];
        stream.read_exact(&mut hdr).ok()?;
        let opcode = hdr[0] & 0x0f;
        let masked = hdr[1] & 0x80 != 0;
        let mut len = (hdr[1] & 0x7f) as usize;
        if len == 126 {
            let mut ext = [0u8; 2];
            stream.read_exact(&mut ext).ok()?;
            len = u16::from_be_bytes(ext) as usize;
        } else if len == 127 {
            let mut ext = [0u8; 8];
            stream.read_exact(&mut ext).ok()?;
            len = u64::from_be_bytes(ext) as usize;
        }
        let mut mask = [0u8; 4];
        if masked {
            stream.read_exact(&mut mask).ok()?;
        }
        let mut payload = vec![0u8; len];
        stream.read_exact(&mut payload).ok()?;
        if masked {
            for (i, b) in payload.iter_mut().enumerate() {
                *b ^= mask[i % 4];
            }
        }
        if opcode == 0x8 {
            return None;
        }
        Some(String::from_utf8_lossy(&payload).to_string())
    }

    fn write_server_frame(stream: &mut std::os::unix::net::UnixStream, text: &str) {
        let payload = text.as_bytes();
        let mut frame = Vec::new();
        frame.push(0x81u8);
        if payload.len() < 126 {
            frame.push(payload.len() as u8);
        } else if payload.len() < 65536 {
            frame.push(126);
            frame.extend_from_slice(&(payload.len() as u16).to_be_bytes());
        } else {
            frame.push(127);
            frame.extend_from_slice(&(payload.len() as u64).to_be_bytes());
        }
        frame.extend_from_slice(payload);
        let _ = stream.write_all(&frame);
    }

    fn serve_conn(mut stream: std::os::unix::net::UnixStream, log: std::sync::Arc<std::sync::Mutex<Vec<String>>>) {
        // Handshake: read the HTTP head, answer 101.
        let mut head = Vec::new();
        let mut byte = [0u8; 1];
        while !head.ends_with(b"\r\n\r\n") {
            if stream.read(&mut byte).unwrap_or(0) == 0 {
                return;
            }
            head.push(byte[0]);
        }
        let head_text = String::from_utf8_lossy(&head).to_string();
        let mut key = "";
        for line in head_text.lines() {
            if line.to_ascii_lowercase().starts_with("sec-websocket-key:") {
                key = line.splitn(2, ':').nth(1).unwrap_or("").trim();
            }
        }
        let accept = ws::base64_encode(&ws::sha1(
            format!("{}{}", key, "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").as_bytes(),
        ));
        let resp = format!(
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {}\r\nSec-WebSocket-Protocol: rex.control.v1\r\n\r\n",
            accept
        );
        if stream.write_all(resp.as_bytes()).is_err() {
            return;
        }
        let mut attached = false;
        loop {
            let text = match read_server_frame(&mut stream) {
                Some(t) => t,
                None => return,
            };
            let msg = match Json::parse(&text) {
                Ok(m) => m,
                Err(_) => continue,
            };
            match msg.get("type").and_then(|t| t.as_str()) {
                Some("hello") => {
                    write_server_frame(
                        &mut stream,
                        r#"{"type":"welcome","protocol":"rex.control.v1","limits":{"max_message_bytes":1048576},"client":{"id":"client:fake-1","reconnect_token":"tok"},"api_revision":31,"api_server_revision":31}"#,
                    );
                }
                Some("request") => {
                    let id = msg.get("id").and_then(|i| i.as_str()).unwrap_or("").to_string();
                    let method = msg.get("method").and_then(|m| m.as_str()).unwrap_or("").to_string();
                    log.lock().unwrap().push(method.clone());
                    let reply = match method.as_str() {
                        "server.version" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"rex_version":"9.9.9-test","api_revision":31}}}}"#,
                            id
                        ),
                        "server.status" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"pid":4242,"instance_id":"inst-fake","host_id":"host-fake-1","started_at":"2026-12-07T00:00:00Z","exit_empty":true,"session_count":0,"tailscale":{{"state":"needs_login","auth_url":"https://login.tailscale.com/a/fake123","allow_tailnet_members":true,"https":{{"state":"pending"}}}},"pairing":{{"state":"off"}},"api_revision":31,"config":{{"generation":7,"hash":"abc123"}},"listeners":[{{"endpoint":"unix:///run/rex.sock","transport":"unix","primary":true}}]}}}}"#,
                            id
                        ),
                        "server.whoami" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"account":"vector","principal":{{"kind":"peer","transport":"unix"}}}}}}"#,
                            id
                        ),
                        "server.tailscale.enable" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"tailscale":{{"state":"starting","allow_tailnet_members":true,"https":{{"state":"pending"}}}}}}}}"#,
                            id
                        ),
                        "server.tailscale.login" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"tailscale":{{"state":"needs_login","auth_url":"https://login.tailscale.com/a/fake123","allow_tailnet_members":true,"https":{{"state":"pending"}}}}}}}}"#,
                            id
                        ),
                        "server.tailscale.disable" => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"payload":{{"tailscale":{{"state":"disabled","allow_tailnet_members":true}}}}}}"#,
                            id
                        ),
                        "session.attach" => {
                            attached = true;
                            format!(
                                r#"{{"type":"response","id":"{}","seq":0,"payload":{{"client_id":"client:fake-1","view":{{"session_id":"session:fake-1","windows":[]}}}}}}"#,
                                id
                            )
                        }
                        "block.method" => {
                            // The resume fixture carries secrets on
                            // purpose: an api-key value in the
                            // command, a differing reported_command,
                            // and env values — the shaping under
                            // test must mask or drop every one.
                            let inner = msg
                                .get("payload")
                                .and_then(|p| p.get("method"))
                                .and_then(|m| m.as_str())
                                .unwrap_or("")
                                .to_string();
                            if inner == "program_resume_records" {
                                format!(
                                    r#"{{"type":"response","id":"{}","seq":0,"payload":{{"records":[{{"owner":{{"pid":99,"name":"claude"}},"program":"claude","cwd":"/home/vector/proj","reported_at":"2026-12-07T00:00:00Z","chosen":true,"trusted":true,"rule":"claude","command":["claude","--api-key","sk-FAKESECRET1234567890abcd","--resume","sess-1"],"reported_command":["claude","--api-key","sk-FAKESECRET1234567890abcd","--resume","sess-1","--extra"],"env":["AWS_SECRET_ACCESS_KEY=FAKESECRETVALUE","CLAUDE_HOME=/home/vector/.claude"]}},{{"owner":{{"pid":100,"name":"bash"}},"program":"mytool","reported_at":"2026-12-07T00:01:00Z","untrusted_reason":"no_rule","command":["mytool","--token=FAKESECRET0987654321abcd"]}}]}}}}"#,
                                    id
                                )
                            } else {
                                format!(
                                    r#"{{"type":"response","id":"{}","seq":0,"error":{{"code":"method_not_found","message":"no handler for method","status":404}}}}"#,
                                    id
                                )
                            }
                        }
                        "session.view" => {
                            if attached {
                                format!(
                                    r#"{{"type":"response","id":"{}","seq":1,"payload":{{"session_id":"session:fake-1","label":"fake","windows":[]}}}}"#,
                                    id
                                )
                            } else {
                                format!(
                                    r#"{{"type":"response","id":"{}","seq":0,"error":{{"code":"conflict","message":"stream is not attached to session session:fake-1","status":409}}}}"#,
                                    id
                                )
                            }
                        }
                        _ => format!(
                            r#"{{"type":"response","id":"{}","seq":0,"error":{{"code":"method_not_found","message":"no handler for method","status":404}}}}"#,
                            id
                        ),
                    };
                    // An event frame before the response, to prove
                    // the bridge skips non-response frames.
                    if method == "session.view" {
                        write_server_frame(
                            &mut stream,
                            r#"{"type":"event","seq":7,"payload":{"type":"session_event","payload":{}}}"#,
                        );
                    }
                    write_server_frame(&mut stream, &reply);
                }
                _ => {}
            }
        }
    }

    #[test]
    fn call_roundtrip_and_attach_gate() {
        let fake = start_fake();
        std::env::set_var("REX_NO_AUTOSTART", "1");
        let mut bridge = Bridge::connect(&fake.path).unwrap();
        assert_eq!(bridge.client_id, "client:fake-1");
        let version = bridge.call("server.version", Json::obj(vec![])).unwrap();
        assert_eq!(
            version.get("rex_version").and_then(|v| v.as_str()),
            Some("9.9.9-test")
        );
        // session.view carries a session_id: the bridge must
        // attach first (the fake 409s otherwise).
        let view = bridge
            .call(
                "session.view",
                Json::obj(vec![("session_id", Json::Str("session:fake-1".into()))]),
            )
            .unwrap();
        assert_eq!(view.get("label").and_then(|v| v.as_str()), Some("fake"));
        let methods = fake.log.lock().unwrap().clone();
        assert_eq!(
            methods,
            vec!["server.version", "session.attach", "session.view"]
        );
        // Second view: already attached, no second attach.
        let _ = bridge
            .call(
                "session.view",
                Json::obj(vec![("session_id", Json::Str("session:fake-1".into()))]),
            )
            .unwrap();
        let methods = fake.log.lock().unwrap().clone();
        assert_eq!(methods.len(), 4);
    }

    #[test]
    fn tailscale_verbs_roundtrip() {
        let fake = start_fake();
        std::env::set_var("REX_NO_AUTOSTART", "1");
        let mut bridge = Bridge::connect(&fake.path).unwrap();
        // enable: hostname + the required allow flag ride the
        // payload, exactly as the panel's Settings seat sends them.
        let reply = bridge
            .call(
                "server.tailscale.enable",
                Json::obj(vec![
                    ("allow_tailnet_members", Json::Bool(true)),
                    ("hostname", Json::Str("omen-02-rex".into())),
                ]),
            )
            .unwrap();
        let ts = reply.get("tailscale").unwrap();
        assert_eq!(ts.get("state").and_then(|v| v.as_str()), Some("starting"));
        // login: the sign-in link rides the reply while the state
        // is needs_login.
        let reply = bridge
            .call("server.tailscale.login", Json::obj(vec![]))
            .unwrap();
        let ts = reply.get("tailscale").unwrap();
        assert_eq!(
            ts.get("state").and_then(|v| v.as_str()),
            Some("needs_login")
        );
        assert_eq!(
            ts.get("auth_url").and_then(|v| v.as_str()),
            Some("https://login.tailscale.com/a/fake123")
        );
        // disable: state flips, the sign-in is kept server-side.
        let reply = bridge
            .call("server.tailscale.disable", Json::obj(vec![]))
            .unwrap();
        let ts = reply.get("tailscale").unwrap();
        assert_eq!(ts.get("state").and_then(|v| v.as_str()), Some("disabled"));
        let methods = fake.log.lock().unwrap().clone();
        assert_eq!(
            methods,
            vec![
                "server.tailscale.enable",
                "server.tailscale.login",
                "server.tailscale.disable"
            ]
        );
    }

    #[test]
    fn config_read_merges_status_and_whoami() {
        let fake = start_fake();
        std::env::set_var("REX_NO_AUTOSTART", "1");
        let mut bridge = Bridge::connect(&fake.path).unwrap();
        let config = read_config(&mut bridge).unwrap();
        let status = config.get("status").unwrap();
        assert_eq!(
            status.get("host_id").and_then(|v| v.as_str()),
            Some("host-fake-1")
        );
        let ts = status.get("tailscale").unwrap();
        assert_eq!(
            ts.get("state").and_then(|v| v.as_str()),
            Some("needs_login")
        );
        assert_eq!(
            ts.get("auth_url").and_then(|v| v.as_str()),
            Some("https://login.tailscale.com/a/fake123")
        );
        let cfg = status.get("config").unwrap();
        assert!(matches!(cfg.get("generation"), Some(Json::Num(n)) if *n == 7.0));
        assert_eq!(cfg.get("hash").and_then(|v| v.as_str()), Some("abc123"));
        let whoami = config.get("whoami").unwrap();
        assert_eq!(
            whoami.get("account").and_then(|v| v.as_str()),
            Some("vector")
        );
        let methods = fake.log.lock().unwrap().clone();
        assert_eq!(methods, vec!["server.status", "server.whoami"]);
    }

    #[test]
    fn resume_read_attaches_and_redacts() {
        let fake = start_fake();
        std::env::set_var("REX_NO_AUTOSTART", "1");
        let mut bridge = Bridge::connect(&fake.path).unwrap();
        let resume = read_resume(&mut bridge, "session:fake-1", "block:fake-term").unwrap();
        // No secret value survives the shaping, anywhere.
        let text = resume.to_string();
        assert!(!text.contains("FAKESECRET"), "leaked secret: {}", text);
        assert_eq!(resume.get("count"), Some(&Json::Num(2.0)));
        assert_eq!(
            resume
                .get("chosen_index")
                .and_then(|v| match v {
                    Json::Num(n) => Some(*n),
                    _ => None,
                }),
            Some(0.0)
        );
        let records = match resume.get("records") {
            Some(Json::Arr(items)) => items.clone(),
            other => panic!("records not an array: {:?}", other),
        };
        let first = &records[0];
        assert_eq!(first.get("program").and_then(|v| v.as_str()), Some("claude"));
        assert_eq!(first.get("cwd").and_then(|v| v.as_str()), Some("/home/vector/proj"));
        assert!(matches!(first.get("chosen"), Some(Json::Bool(true))));
        assert!(matches!(first.get("trusted"), Some(Json::Bool(true))));
        assert_eq!(first.get("rule").and_then(|v| v.as_str()), Some("claude"));
        // The api-key value is masked; the rest of the command
        // keeps its shape.
        let command = match first.get("command") {
            Some(Json::Arr(items)) => items.clone(),
            other => panic!("command not an array: {:?}", other),
        };
        let command: Vec<String> = command
            .iter()
            .map(|item| item.as_str().unwrap_or("").to_string())
            .collect();
        assert_eq!(
            command,
            vec!["claude", "--api-key", MASK, "--resume", "sess-1"]
        );
        assert!(matches!(
            first.get("command_masked"),
            Some(Json::Bool(true))
        ));
        // reported_command differed and is NOT carried.
        assert!(matches!(
            first.get("reported_differs"),
            Some(Json::Bool(true))
        ));
        assert!(first.get("reported_command").is_none());
        // env rides as names only.
        let env_names = match first.get("env_names") {
            Some(Json::Arr(items)) => items.clone(),
            other => panic!("env_names not an array: {:?}", other),
        };
        let env_names: Vec<&str> =
            env_names.iter().filter_map(|i| i.as_str()).collect();
        assert_eq!(env_names, vec!["AWS_SECRET_ACCESS_KEY", "CLAUDE_HOME"]);
        let second = &records[1];
        assert_eq!(
            second.get("untrusted_reason").and_then(|v| v.as_str()),
            Some("no_rule")
        );
        let command = match second.get("command") {
            Some(Json::Arr(items)) => items.clone(),
            other => panic!("command not an array: {:?}", other),
        };
        let command: Vec<String> = command
            .iter()
            .map(|item| item.as_str().unwrap_or("").to_string())
            .collect();
        assert_eq!(command, vec!["mytool", &format!("--token={}", MASK)]);
        // Attach preceded the block.method call (the payload
        // carries the session_id, so the bridge attached first).
        let methods = fake.log.lock().unwrap().clone();
        assert_eq!(methods, vec!["session.attach", "block.method"]);
    }

    #[test]
    fn redact_command_shapes() {
        // A bare long opaque token is masked; ordinary words and
        // paths are not.
        let (out, masked) = redact_command(&[
            "prog".to_string(),
            "a1b2c3d4e5f6a7b8c9d0".to_string(),
            "hello".to_string(),
            "/home/vector/file.txt".to_string(),
        ]);
        assert!(masked);
        assert_eq!(out[1], MASK);
        assert_eq!(out[2], "hello");
        assert_eq!(out[3], "/home/vector/file.txt");
        // The program element is never masked, even token-shaped.
        let (out, _) = redact_command(&["a1b2c3d4e5f6a7b8c9d0".to_string()]);
        assert_eq!(out[0], "a1b2c3d4e5f6a7b8c9d0");
    }

    #[test]
    fn api_error_maps_to_api_variant() {
        let fake = start_fake();
        std::env::set_var("REX_NO_AUTOSTART", "1");
        let mut bridge = Bridge::connect(&fake.path).unwrap();
        let err = bridge.call("bogus.method", Json::obj(vec![])).unwrap_err();
        match err {
            CallError::Api { code, status, .. } => {
                assert_eq!(code, "method_not_found");
                assert_eq!(status, Some(404.0));
            }
            other => panic!("expected Api error, got {:?}", other),
        }
    }

    #[test]
    fn missing_socket_is_transport() {
        std::env::set_var("REX_NO_AUTOSTART", "1");
        match Bridge::connect("/tmp/rex-bridge-no-such-sock/sock") {
            Err(err) => assert!(matches!(err, CallError::Transport(_))),
            Ok(_) => panic!("expected a transport error"),
        }
    }
}
