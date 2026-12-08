//! walkie-core — SOM-DOC-11170 Rex Walkie session core.
//!
//! Composes two existing, exercised constructions through their
//! public APIs only. NO new handshake is defined in this crate.
//!
//!   CALL SETUP — pqbind (Josef D. Long, AGPL, black-box public
//!   API: HybridIdentity / Pin / MemoryRegistry / Binding /
//!   StreamFrames / connect / accept), with the DUAL channel value
//!   (SHA-512 of both seats' fresh 32-byte nonces) — the
//!   composition the SOM-DOC-11150 rig proved restores both the
//!   relay and dictation properties (rig cases b2/b3/b4, a-dual).
//!   Enrollment is pin-before-trust: a seat card (hybrid public
//!   key + pin + ML-DSA key + factor set) is exchanged out-of-band
//!   and enrolled before any bind; an unenrolled key meets the
//!   same uniform REFUSED as a bad proof (rig cases e/f).
//!
//!   MEDIA SEAL — pqstream (SoMaCoSF, as-is): the call's media
//!   record is a factor-set channel established through
//!   CeremonyBook::establish — the crate's only validated path.
//!   The book lives at the answering seat (the crate's local
//!   ceremony shape: key material is provisioned at establishment
//!   in one place); the caller proves possession of its ML-DSA key
//!   over the book's challenge, with the presentation carried over
//!   the pqbind-bound session. Each talk burst's PCM frames are
//!   sealed with Channel::send under the SENDER's direction (the
//!   direction key is salted by the sender's own factor set, so
//!   provenance is a property of the key schedule), the new
//!   direction lines are persisted through pqstream's `store` and
//!   published as walkie.frame blocks on the 11167 stream grammar.
//!   Playback audio crosses the wire inside the pqbind-bound
//!   session (itself the authenticated encrypted channel); the
//!   pqstream seal is the tamper-evident record of the call. A
//!   two-process pqstream channel — each seat holding only its
//!   own direction keys — is NOT expressible through the crate's
//!   public API today and is named as gated future work behind
//!   the section-6 review (SOM-DOC-11112), not built here.
//!
//! Wire grammar (control phase, pre-bind): newline-delimited JSON
//! envelopes shaped like rex.control.v1, exactly the rig's panel
//! pattern. App phase (post-bind): newline-delimited JSON over the
//! bound frame parts. Media: PCM s16le 16 kHz mono, framed at
//! 100 ms (3200 bytes), base64 per frame line.
//!
//! Subcommands: init | card | enroll | serve | call | ping | status

use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use pqbind::{
    accept, connect, Binding, Enrollment, HybridIdentity, MemoryRegistry, PeerId, Pin,
    PublicIdentity, StreamFrames,
};
use pqstream::ceremony::{prove_possession, CeremonyBook, Presentation};
use pqstream::lens::{Factor, FactorSet};
use pqstream::signer::{CheckpointSigner, MlDsa65Signer};
use sha2::{Digest, Sha256, Sha512};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader, ReadHalf};
use tokio::net::{TcpListener, TcpStream};

const APP_LABEL: &[u8] = b"rex-walkie/v1";
const FRAME_BYTES: usize = 3200; // 100 ms of s16le 16 kHz mono
const RATE: u32 = 16000;

// ---------------------------------------------------------------- util

fn rand_bytes(n: usize) -> Vec<u8> {
    let mut b = vec![0u8; n];
    getrandom::fill(&mut b).expect("os rng");
    b
}

fn hexs(b: &[u8]) -> String {
    hex::encode(b)
}

fn unhex(s: &str) -> Vec<u8> {
    hex::decode(s).unwrap_or_default()
}

fn sha256_hex(b: &[u8]) -> String {
    let mut h = Sha256::new();
    h.update(b);
    hexs(&h.finalize())
}

fn dual_value(a_nonce: &[u8], b_nonce: &[u8]) -> [u8; 64] {
    let mut h = Sha512::new();
    h.update(a_nonce);
    h.update(b_nonce);
    h.finalize().into()
}

fn now_unix() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// ISO-8601 UTC timestamp (the stream grammar's ts is a string;
/// 11167 envelopes carry the box's local offset, walkie blocks
/// carry UTC — the sequence, not the offset, is the evidence).
fn iso_now() -> String {
    let secs = now_unix() as i64;
    let (days, rem) = (secs.div_euclid(86400), secs.rem_euclid(86400));
    let (hh, mm, ss) = (rem / 3600, (rem % 3600) / 60, rem % 60);
    // civil-from-days (Howard Hinnant's algorithm)
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let doe = z.rem_euclid(146097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!("{y:04}-{m:02}-{d:02}T{hh:02}:{mm:02}:{ss:02}Z")
}

fn write_file_600(path: &Path, data: &[u8]) -> std::io::Result<()> {
    std::fs::write(path, data)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

// ---------------------------------------------------------------- seat

#[derive(Clone, serde::Serialize, serde::Deserialize)]
struct FactorJson {
    kind: String,
    value: serde_json::Value,
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
struct SeatCard {
    seat_id: String,
    endpoint: String,
    hybrid_pub: String,
    pin: String,
    dsa_pk: String,
    factors: Vec<FactorJson>,
}

fn factor_to_json(f: &Factor) -> FactorJson {
    match f {
        Factor::Org(s) => FactorJson { kind: "org".into(), value: s.clone().into() },
        Factor::Tick(t) => FactorJson { kind: "tick".into(), value: (*t).into() },
        Factor::Job(s) => FactorJson { kind: "job".into(), value: s.clone().into() },
        Factor::Task(s) => FactorJson { kind: "task".into(), value: s.clone().into() },
        Factor::BotType(s) => FactorJson { kind: "bottype".into(), value: s.clone().into() },
        Factor::GeoHex(s) => FactorJson { kind: "geohex".into(), value: s.clone().into() },
        Factor::Handle(s) => FactorJson { kind: "handle".into(), value: s.clone().into() },
        Factor::Other(k, v) => FactorJson {
            kind: format!("other:{k}"),
            value: hexs(v).into(),
        },
    }
}

fn factor_from_json(f: &FactorJson) -> Option<Factor> {
    let s = f.value.as_str().unwrap_or("");
    Some(match f.kind.as_str() {
        "org" => Factor::Org(s.into()),
        "tick" => Factor::Tick(f.value.as_u64()?),
        "job" => Factor::Job(s.into()),
        "task" => Factor::Task(s.into()),
        "bottype" => Factor::BotType(s.into()),
        "geohex" => Factor::GeoHex(s.into()),
        "handle" => Factor::Handle(s.into()),
        k if k.starts_with("other:") => {
            Factor::Other(k[6..].parse().ok()?, unhex(s))
        }
        _ => return None,
    })
}

fn card_factors(card: &SeatCard) -> FactorSet {
    let fs: Vec<Factor> = card.factors.iter().filter_map(factor_from_json).collect();
    FactorSet::of(&fs)
}

fn seat_factors(seat_id: &str) -> FactorSet {
    FactorSet::of(&[
        Factor::Handle(seat_id.to_string()),
        Factor::Org("somacosf".into()),
        Factor::BotType("rex-walkie".into()),
    ])
}

struct Seat {
    dir: PathBuf,
    card: SeatCard,
    hybrid_seed: [u8; 32],
    dsa_seed: Vec<u8>,
}

impl Seat {
    fn identity(&self) -> HybridIdentity {
        HybridIdentity::from_seed(&self.hybrid_seed).expect("identity from seed")
    }
    fn peers_dir(&self) -> PathBuf {
        self.dir.join("peers")
    }
    fn peer_cards(&self) -> Vec<SeatCard> {
        let mut out = Vec::new();
        if let Ok(rd) = std::fs::read_dir(self.peers_dir()) {
            for e in rd.flatten() {
                if e.path().extension().map(|x| x == "json").unwrap_or(false) {
                    if let Ok(t) = std::fs::read_to_string(e.path()) {
                        if let Ok(c) = serde_json::from_str::<SeatCard>(&t) {
                            out.push(c);
                        }
                    }
                }
            }
        }
        out.sort_by(|a, b| a.seat_id.cmp(&b.seat_id));
        out
    }
    fn peer_card(&self, seat_id: &str) -> Option<SeatCard> {
        self.peer_cards().into_iter().find(|c| c.seat_id == seat_id)
    }
    fn registry(&self) -> MemoryRegistry {
        let path = self.dir.join("registry.bin");
        if let Ok(bytes) = std::fs::read(&path) {
            if let Ok(r) = MemoryRegistry::decode(&bytes) {
                return r;
            }
        }
        MemoryRegistry::new()
    }
}

fn load_seat(dir: &Path) -> Result<Seat, String> {
    let card: SeatCard = serde_json::from_str(
        &std::fs::read_to_string(dir.join("card.json")).map_err(|e| format!("read card: {e}"))?,
    )
    .map_err(|e| format!("parse card: {e}"))?;
    let seed_hex = std::fs::read_to_string(dir.join("hybrid.seed"))
        .map_err(|e| format!("read hybrid.seed: {e}"))?;
    let seed_bytes = unhex(seed_hex.trim());
    let hybrid_seed: [u8; 32] =
        seed_bytes.try_into().map_err(|_| "hybrid.seed must hold 32 bytes".to_string())?;
    let dsa_hex = std::fs::read_to_string(dir.join("dsa.seed"))
        .map_err(|e| format!("read dsa.seed: {e}"))?;
    let dsa_seed = unhex(dsa_hex.trim());
    Ok(Seat { dir: dir.to_path_buf(), card, hybrid_seed, dsa_seed })
}

// ---------------------------------------------------------------- state: stream + receipts

struct StateOut {
    state_dir: PathBuf,
}

impl StateOut {
    fn receipts_path(&self) -> PathBuf {
        self.state_dir.join("receipts.jsonl")
    }
    fn receipt(&self, kind: &str, fields: serde_json::Value) {
        let mut entry = serde_json::json!({"ts": iso_now(), "kind": kind});
        if let (Some(o), Some(f)) = (entry.as_object_mut(), fields.as_object()) {
            for (k, v) in f {
                o.insert(k.clone(), v.clone());
            }
        }
        let _ = std::fs::create_dir_all(&self.state_dir);
        if let Ok(mut fh) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.receipts_path())
        {
            use std::io::Write as _;
            let _ = writeln!(fh, "{entry}");
        }
    }
    fn stream_raw_path(&self, stream_id: &str) -> PathBuf {
        let d = self.state_dir.join("streams").join(stream_id);
        let _ = std::fs::create_dir_all(&d);
        d.join("raw.jsonl")
    }
    /// Append one envelope in the 11167 grammar; seq = line count + 1.
    fn stream_append(&self, stream_id: &str, block: serde_json::Value) -> u64 {
        let path = self.stream_raw_path(stream_id);
        let seq = if path.exists() {
            std::fs::read_to_string(&path).map(|t| t.lines().count() as u64).unwrap_or(0)
        } else {
            0
        } + 1;
        let env = serde_json::json!({
            "v": "rex.control.v1", "kind": "stream.block",
            "stream": stream_id, "seq": seq, "ts": iso_now(),
            "block": block});
        if let Ok(mut fh) = std::fs::OpenOptions::new().create(true).append(true).open(&path) {
            use std::io::Write as _;
            let _ = writeln!(fh, "{env}");
        }
        seq
    }
}

// ---------------------------------------------------------------- line IO

async fn write_line<W: AsyncWriteExt + Unpin>(w: &mut W, line: &str) -> std::io::Result<()> {
    w.write_all(line.as_bytes()).await?;
    w.write_all(b"\n").await?;
    w.flush().await
}

/// Buffered line reader for the control phase; converts into a
/// Chain at the bind switch so read-ahead bytes are not lost (the
/// rig's PreReader pattern, SOM-DOC-11150).
struct PreReader {
    inner: ReadHalf<TcpStream>,
    buf: Vec<u8>,
    start: usize,
}

impl PreReader {
    fn new(inner: ReadHalf<TcpStream>) -> Self {
        PreReader { inner, buf: Vec::new(), start: 0 }
    }
    async fn read_line(&mut self) -> std::io::Result<Option<String>> {
        loop {
            if let Some(pos) = self.buf[self.start..].iter().position(|&b| b == b'\n') {
                let end = self.start + pos;
                let line = String::from_utf8_lossy(&self.buf[self.start..end]).into_owned();
                self.start = end + 1;
                if self.start == self.buf.len() {
                    self.buf.clear();
                    self.start = 0;
                }
                return Ok(Some(line));
            }
            let mut chunk = [0u8; 8192];
            let n = self.inner.read(&mut chunk).await?;
            if n == 0 {
                if self.start < self.buf.len() {
                    let line = String::from_utf8_lossy(&self.buf[self.start..]).into_owned();
                    self.buf.clear();
                    self.start = 0;
                    return Ok(Some(line));
                }
                return Ok(None);
            }
            self.buf.extend_from_slice(&chunk[..n]);
        }
    }
    fn into_chain(self) -> tokio::io::Chain<Cursor<Vec<u8>>, ReadHalf<TcpStream>> {
        let rest = self.buf[self.start..].to_vec();
        Cursor::new(rest).chain(self.inner)
    }
}

async fn read_json_line<R: AsyncBufReadExt + Unpin>(
    br: &mut R,
) -> Result<serde_json::Value, String> {
    let mut line = String::new();
    let n = br.read_line(&mut line).await.map_err(|e| format!("read: {e}"))?;
    if n == 0 {
        return Err("connection closed".into());
    }
    serde_json::from_str(line.trim()).map_err(|e| format!("bad json line: {e}"))
}

// ---------------------------------------------------------------- PCM framing

/// Split PCM into 100 ms frames (last frame may be short).
fn split_frames(pcm: &[u8]) -> Vec<&[u8]> {
    pcm.chunks(FRAME_BYTES).collect()
}

fn wav_bytes(pcm: &[u8]) -> Vec<u8> {
    // canonical 44-byte PCM WAV header, s16le mono 16 kHz
    let mut out = Vec::with_capacity(44 + pcm.len());
    let data_len = pcm.len() as u32;
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + data_len).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&1u16.to_le_bytes()); // mono
    out.extend_from_slice(&RATE.to_le_bytes());
    out.extend_from_slice(&(RATE * 2).to_le_bytes()); // byte rate
    out.extend_from_slice(&2u16.to_le_bytes()); // block align
    out.extend_from_slice(&16u16.to_le_bytes()); // bits
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_len.to_le_bytes());
    out.extend_from_slice(pcm);
    out
}

// ---------------------------------------------------------------- publish helper

struct CallLog {
    published: std::collections::HashMap<String, usize>,
}

impl CallLog {
    fn new() -> Self {
        CallLog { published: std::collections::HashMap::new() }
    }
    /// Publish any not-yet-published direction lines as walkie.frame
    /// blocks on the "walkie" stream. Returns lines published.
    fn publish_new(
        &mut self,
        st: &StateOut,
        channel: &pqstream::channel::Channel,
        call_id: &str,
        directions: &[String],
    ) -> usize {
        let mut n = 0;
        for dir in directions {
            let lines = match channel.lines_from(dir) {
                Ok(l) => l.to_vec(),
                Err(_) => continue,
            };
            let start = *self.published.get(dir).unwrap_or(&0);
            for line in &lines[start..] {
                st.stream_append(
                    "walkie",
                    serde_json::json!({
                        "type": "walkie.frame", "call": call_id,
                        "from": dir,
                        "line": serde_json::to_value(line).unwrap_or(serde_json::Value::Null)}),
                );
                n += 1;
            }
            self.published.insert(dir.clone(), lines.len());
        }
        n
    }
}

fn persist_lines(seat: &Seat, call_id: &str, channel: &pqstream::channel::Channel, directions: &[String]) {
    let dir = seat.dir.join("calls").join(call_id);
    let _ = std::fs::create_dir_all(&dir);
    for d in directions {
        if let Ok(lines) = channel.lines_from(d) {
            if lines.is_empty() {
                continue;
            }
            let path = dir.join(format!("from-{d}.jsonl"));
            let _ = std::fs::remove_file(&path);
            if pqstream::store::create_stream_file(&path, &lines[0]).is_ok() {
                let _ = pqstream::store::append_lines(&path, &lines[1..]);
            }
        }
    }
}

// ---------------------------------------------------------------- serve

struct ServeArgs {
    seat_dir: PathBuf,
    state_dir: PathBuf,
    listen: String,
    send_pcm: Vec<PathBuf>,
    autoplay: bool,
}

async fn handle_conn(stream: TcpStream, seat: Arc<Seat>, args: Arc<ServeArgs>) {
    let st = StateOut { state_dir: args.state_dir.clone() };
    let (rh, mut wh) = tokio::io::split(stream);
    let mut pre = PreReader::new(rh);

    // hello / welcome
    let hello_line = match pre.read_line().await {
        Ok(Some(l)) => l,
        _ => return,
    };
    let hello: serde_json::Value =
        serde_json::from_str(&hello_line).unwrap_or(serde_json::json!({}));
    let claimed_seat = hello["seat"].as_str().unwrap_or("").to_string();
    let _ = write_line(
        &mut wh,
        &serde_json::json!({
            "type": "welcome", "protocol": "rex.control.v1",
            "seat": seat.card.seat_id, "pin": seat.card.pin,
            "walkie": "rex-walkie/v1"})
        .to_string(),
    )
    .await;

    // control phase: dual-contribution exchange, then call.bind
    let mut host_nonce: Option<Vec<u8>> = None;
    let mut channel_value: Option<[u8; 64]> = None;
    loop {
        let line = match pre.read_line().await {
            Ok(Some(l)) => l,
            _ => return, // ping or disconnect: presence probe ends here
        };
        if line.trim().is_empty() {
            continue;
        }
        let req: serde_json::Value =
            serde_json::from_str(&line).unwrap_or(serde_json::json!({}));
        let id = req["id"].as_str().unwrap_or("control-0").to_string();
        match req["method"].as_str().unwrap_or("") {
            "call.attach" => {
                let n = rand_bytes(32);
                host_nonce = Some(n.clone());
                let _ = write_line(&mut wh, &serde_json::json!({
                    "type": "response", "id": id,
                    "payload": {"variant": "dual", "host_nonce": hexs(&n)}})
                    .to_string()).await;
            }
            "call.contribute" => {
                let hn = match &host_nonce {
                    Some(n) => n.clone(),
                    None => return,
                };
                let cn = unhex(req["payload"]["caller_nonce"].as_str().unwrap_or(""));
                if cn.len() != 32 {
                    return;
                }
                channel_value = Some(dual_value(&cn, &hn));
                let _ = write_line(&mut wh, &serde_json::json!({
                    "type": "response", "id": id, "payload": {"ready": true}})
                    .to_string()).await;
            }
            "call.bind" => break,
            _ => {
                let _ = write_line(&mut wh, &serde_json::json!({
                    "type": "response", "id": id,
                    "error": {"code": "unknown_method", "message": "no such verb"}})
                    .to_string()).await;
            }
        }
    }
    let value = match channel_value {
        Some(v) => v,
        None => return,
    };

    // bind phase: pqbind owns the wire
    let binding = match Binding::new(APP_LABEL, value) {
        Ok(b) => b,
        Err(_) => return,
    };
    let reader = pre.into_chain();
    let mut frames = StreamFrames::new(reader, wh, binding);
    let identity = seat.identity();
    let own_peer = PeerId::new(seat.card.seat_id.clone().into_bytes()).expect("own peer id");
    let registry = seat.registry();
    let established = accept(&mut frames, &identity, &own_peer, &PeerId::anonymous(), &registry).await;
    let est = match established {
        Ok(e) => e,
        Err(_) => {
            st.receipt("walkie-bind-refused", serde_json::json!({
                "seat": seat.card.seat_id, "claimed_seat": claimed_seat,
                "result": "refused"}));
            return;
        }
    };
    let peer_pin = Pin::of(est.peer_key()).to_hex();
    let caller_card = seat.peer_cards().into_iter().find(|c| c.pin == peer_pin);
    let caller_card = match caller_card {
        Some(c) => c,
        None => return, // bound but not enrolled as a walkie seat: stop
    };
    let caller_id = caller_card.seat_id.clone();
    st.receipt("walkie-bind", serde_json::json!({
        "seat": seat.card.seat_id, "peer": caller_id, "pin": peer_pin,
        "channel_value": "dual", "result": "ok"}));

    let (r, mut w) = frames.into_parts();
    let mut br = BufReader::new(r);

    // app phase
    let mut channel: Option<pqstream::channel::Channel> = None;
    let mut call_id = String::new();
    let mut log = CallLog::new();
    let mut directions: Vec<String> = Vec::new();
    let call_start = now_unix();
    let mut frames_by_dir: std::collections::HashMap<String, u64> = std::collections::HashMap::new();

    loop {
        let msg = match read_json_line(&mut br).await {
            Ok(m) => m,
            Err(_) => break,
        };
        match msg["type"].as_str().unwrap_or("") {
            "call.open" => {
                call_id = msg["call_id"].as_str().unwrap_or("call").to_string();
                // ceremony: the book lives here (validated path)
                let mut book = CeremonyBook::new();
                let own_factors = seat_factors(&seat.card.seat_id);
                let own_pk = match MlDsa65Signer.verifying_key(&seat.dsa_seed) {
                    Ok(pk) => pk,
                    Err(_) => break,
                };
                let caller_factors = card_factors(&caller_card);
                let caller_pk = unhex(&caller_card.dsa_pk);
                if book.register(&seat.card.seat_id, &own_pk, &own_factors).is_err()
                    || book.register(&caller_id, &caller_pk, &caller_factors).is_err()
                {
                    let _ = write_line(&mut w, &serde_json::json!({
                        "type": "call.refused", "reason": "ceremony registration failed"})
                        .to_string()).await;
                    break;
                }
                let challenge = book.challenge();
                let _ = write_line(&mut w, &serde_json::json!({
                    "type": "ceremony.challenge", "challenge": hexs(&challenge)})
                    .to_string()).await;
                let pres_msg = match read_json_line(&mut br).await {
                    Ok(m) => m,
                    Err(_) => break,
                };
                let pop = unhex(pres_msg["pop"].as_str().unwrap_or(""));
                let caller_pres = Presentation {
                    principal_id: caller_id.clone(),
                    factors: caller_factors,
                    pop,
                };
                let own_pop = match prove_possession(
                    &seat.dsa_seed, &seat.card.seat_id, &own_factors, &challenge,
                ) {
                    Ok(p) => p,
                    Err(_) => break,
                };
                let own_pres = Presentation {
                    principal_id: seat.card.seat_id.clone(),
                    factors: own_factors,
                    pop: own_pop,
                };
                match book.establish(&caller_pres, &own_pres, &challenge) {
                    Ok(ch) => {
                        directions = vec![caller_id.clone(), seat.card.seat_id.clone()];
                        let chan_hex = hexs(&ch.id().to_bytes());
                        st.stream_append("walkie", serde_json::json!({
                            "type": "call.open", "call": call_id,
                            "caller": caller_id, "host": seat.card.seat_id,
                            "channel": chan_hex, "media": ["voice"],
                            "channel_classes": ["voice", "video"]}));
                        log.publish_new(&st, &ch, &call_id, &directions);
                        st.receipt("walkie-call-open", serde_json::json!({
                            "call": call_id, "caller": caller_id,
                            "host": seat.card.seat_id, "channel": chan_hex}));
                        channel = Some(ch);
                        let _ = write_line(&mut w, &serde_json::json!({
                            "type": "call.ready", "call_id": call_id,
                            "channel": chan_hex})
                            .to_string()).await;
                    }
                    Err(e) => {
                        let _ = write_line(&mut w, &serde_json::json!({
                            "type": "call.refused",
                            "reason": format!("ceremony refused: {e}")})
                            .to_string()).await;
                        st.receipt("walkie-call-refused", serde_json::json!({
                            "call": call_id, "peer": caller_id,
                            "reason": "ceremony"}));
                        break;
                    }
                }
            }
            "burst.begin" => {
                let burst_no = msg["burst"].as_u64().unwrap_or(0);
                let n_frames = msg["frames"].as_u64().unwrap_or(0) as usize;
                let mut pcm: Vec<u8> = Vec::new();
                let mut got = 0usize;
                let mut ok = true;
                while got < n_frames {
                    let fm = match read_json_line(&mut br).await {
                        Ok(m) => m,
                        Err(_) => {
                            ok = false;
                            break;
                        }
                    };
                    if fm["type"].as_str() != Some("burst.frame") {
                        ok = false;
                        break;
                    }
                    let raw = base64::engine::general_purpose::STANDARD
                        .decode(fm["pcm_b64"].as_str().unwrap_or(""))
                        .unwrap_or_default();
                    pcm.extend_from_slice(&raw);
                    got += 1;
                }
                let end = match read_json_line(&mut br).await {
                    Ok(m) => m,
                    Err(_) => break,
                };
                if !ok || end["type"].as_str() != Some("burst.end") {
                    break;
                }
                let sha = sha256_hex(&pcm);
                if end["pcm_sha256"].as_str().unwrap_or("") != sha {
                    st.receipt("walkie-burst-corrupt", serde_json::json!({
                        "call": call_id, "burst": burst_no, "from": caller_id}));
                    let _ = write_line(&mut w, &serde_json::json!({
                        "type": "burst.refused", "burst": burst_no,
                        "reason": "pcm sha mismatch"})
                        .to_string()).await;
                    break;
                }
                // seal every frame under the SENDER's direction
                let ch = match channel.as_mut() {
                    Some(c) => c,
                    None => break,
                };
                let frames = split_frames(&pcm);
                let n_sealed = frames.len();
                for f in &frames {
                    if ch.send(&caller_id, f).is_err() {
                        ok = false;
                        break;
                    }
                }
                if !ok {
                    break;
                }
                *frames_by_dir.entry(caller_id.clone()).or_default() += n_sealed as u64;
                let published = log.publish_new(&st, ch, &call_id, &directions);
                // inbox: wav + pcm for playback / caption
                let inbox = seat.dir.join("inbox");
                let _ = std::fs::create_dir_all(&inbox);
                let stem = format!("{call_id}-burst{burst_no}");
                let _ = std::fs::write(inbox.join(format!("{stem}.pcm")), &pcm);
                let _ = std::fs::write(inbox.join(format!("{stem}.wav")), wav_bytes(&pcm));
                if args.autoplay {
                    let wav = inbox.join(format!("{stem}.wav"));
                    let _ = std::process::Command::new("pw-play")
                        .arg(&wav)
                        .stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null())
                        .spawn();
                }
                st.receipt("walkie-burst", serde_json::json!({
                    "call": call_id, "burst": burst_no, "from": caller_id,
                    "to": seat.card.seat_id, "frames": n_sealed,
                    "pcm_bytes": pcm.len(), "pcm_sha256": &sha[..16],
                    "stream_lines_published": published}));
                let _ = write_line(&mut w, &serde_json::json!({
                    "type": "burst.receipt", "burst": burst_no,
                    "frames": n_sealed, "sealed": n_sealed,
                    "pcm_sha256": sha})
                    .to_string()).await;
            }
            "bursts.done" => {
                // host's queued bursts, sealed under the host direction
                let ch = match channel.as_mut() {
                    Some(c) => c,
                    None => break,
                };
                let mut burst_no = 0u64;
                for path in &args.send_pcm {
                    let pcm = match std::fs::read(path) {
                        Ok(p) => p,
                        Err(_) => continue,
                    };
                    burst_no += 1;
                    let frames = split_frames(&pcm);
                    let sha = sha256_hex(&pcm);
                    let _ = write_line(&mut w, &serde_json::json!({
                        "type": "burst.begin", "burst": burst_no,
                        "from": seat.card.seat_id, "frames": frames.len(),
                        "rate": RATE, "format": "s16le", "channels": 1})
                        .to_string()).await;
                    for (i, f) in frames.iter().enumerate() {
                        if ch.send(&seat.card.seat_id, f).is_err() {
                            break;
                        }
                        let _ = write_line(&mut w, &serde_json::json!({
                            "type": "burst.frame", "burst": burst_no, "i": i,
                            "pcm_b64": base64::engine::general_purpose::STANDARD.encode(f)})
                            .to_string()).await;
                    }
                    *frames_by_dir.entry(seat.card.seat_id.clone()).or_default() +=
                        frames.len() as u64;
                    let published = log.publish_new(&st, ch, &call_id, &directions);
                    let _ = write_line(&mut w, &serde_json::json!({
                        "type": "burst.end", "burst": burst_no,
                        "pcm_sha256": sha, "pcm_bytes": pcm.len()})
                        .to_string()).await;
                    st.receipt("walkie-burst", serde_json::json!({
                        "call": call_id, "burst": burst_no,
                        "from": seat.card.seat_id, "to": caller_id,
                        "frames": frames.len(), "pcm_bytes": pcm.len(),
                        "pcm_sha256": &sha[..16],
                        "stream_lines_published": published}));
                }
                let _ = write_line(&mut w, &serde_json::json!({
                    "type": "bursts.done", "bursts": burst_no})
                    .to_string()).await;
            }
            "call.close" => {
                let ch = match channel.as_ref() {
                    Some(c) => c,
                    None => break,
                };
                let verify = ch.verify();
                let verify_s = if verify.is_ok() { "ok" } else { "failed" };
                persist_lines(&seat, &call_id, ch, &directions);
                let duration = now_unix().saturating_sub(call_start);
                st.stream_append("walkie", serde_json::json!({
                    "type": "call.close", "call": call_id,
                    "verify": verify_s, "duration_s": duration,
                    "frames": frames_by_dir}));
                st.receipt("walkie-call-close", serde_json::json!({
                    "call": call_id, "caller": caller_id,
                    "host": seat.card.seat_id, "verify": verify_s,
                    "duration_s": duration, "frames": frames_by_dir}));
                let _ = write_line(&mut w, &serde_json::json!({
                    "type": "call.closed", "call_id": call_id,
                    "verify": verify_s, "duration_s": duration,
                    "frames": frames_by_dir})
                    .to_string()).await;
                break;
            }
            _ => {}
        }
    }
}

async fn run_serve(args: ServeArgs) {
    let seat = Arc::new(load_seat(&args.seat_dir).expect("load seat"));
    let listener = TcpListener::bind(&args.listen).await.expect("bind listen");
    println!(
        "{}",
        serde_json::json!({"ok": true, "verb": "serve", "seat": seat.card.seat_id,
            "listen": args.listen, "pin": seat.card.pin})
    );
    let args = Arc::new(args);
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let s = seat.clone();
                let a = args.clone();
                tokio::spawn(async move { handle_conn(stream, s, a).await });
            }
            Err(_) => break,
        }
    }
}

// ---------------------------------------------------------------- call

struct CallArgs {
    seat_dir: PathBuf,
    state_dir: PathBuf,
    peer: String,
    send_pcm: Vec<PathBuf>,
    recv_dir: PathBuf,
}

async fn run_call(args: CallArgs) -> i32 {
    let st = StateOut { state_dir: args.state_dir.clone() };
    let seat = match load_seat(&args.seat_dir) {
        Ok(s) => s,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    let peer = match seat.peer_card(&args.peer) {
        Some(c) => c,
        None => {
            println!("{}", serde_json::json!({"ok": false,
                "error": format!("peer {} not enrolled", args.peer)}));
            return 2;
        }
    };
    let stream = match TcpStream::connect(&peer.endpoint).await {
        Ok(s) => s,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false,
                "error": format!("connect {}: {e}", peer.endpoint)}));
            return 2;
        }
    };
    let (rh, mut wh) = tokio::io::split(stream);
    let mut pre = PreReader::new(rh);
    let _ = write_line(&mut wh, &serde_json::json!({
        "type": "hello", "seat": seat.card.seat_id, "pin": seat.card.pin,
        "client": {"name": "walkie-core", "kind": "seat"}})
        .to_string()).await;
    let welcome = match pre.read_line().await {
        Ok(Some(l)) => l,
        _ => {
            println!("{}", serde_json::json!({"ok": false, "error": "no welcome"}));
            return 2;
        }
    };
    let welcome: serde_json::Value = serde_json::from_str(&welcome).unwrap_or_default();
    // pin-before-trust: the answering seat must present the enrolled pin
    if welcome["pin"].as_str().unwrap_or("") != peer.pin {
        println!("{}", serde_json::json!({"ok": false, "bind": "refused",
            "error": "answering seat pin does not match the enrolled card"}));
        st.receipt("walkie-bind-refused", serde_json::json!({
            "seat": seat.card.seat_id, "peer": peer.seat_id,
            "result": "refused", "reason": "pin-mismatch"}));
        return 3;
    }
    let mut seq = 0u32;
    let mut next_id = move || {
        seq += 1;
        format!("control-{seq}")
    };
    let id = next_id();
    let _ = write_line(&mut wh, &serde_json::json!({
        "type": "request", "id": id, "method": "call.attach",
        "payload": {"variant": "dual"}})
        .to_string()).await;
    let a = match pre.read_line().await {
        Ok(Some(l)) => l,
        _ => return 2,
    };
    let a: serde_json::Value = serde_json::from_str(&a).unwrap_or_default();
    let host_nonce = unhex(a["payload"]["host_nonce"].as_str().unwrap_or(""));
    if host_nonce.len() != 32 {
        println!("{}", serde_json::json!({"ok": false, "error": "bad host nonce"}));
        return 2;
    }
    let caller_nonce = rand_bytes(32);
    let id = next_id();
    let _ = write_line(&mut wh, &serde_json::json!({
        "type": "request", "id": id, "method": "call.contribute",
        "payload": {"caller_nonce": hexs(&caller_nonce)}})
        .to_string()).await;
    let _ = pre.read_line().await;
    let value = dual_value(&caller_nonce, &host_nonce);
    let id = next_id();
    let _ = write_line(&mut wh, &serde_json::json!({
        "type": "request", "id": id, "method": "call.bind", "payload": {}})
        .to_string()).await;

    let binding = match Binding::new(APP_LABEL, value) {
        Ok(b) => b,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": format!("binding: {e}")}));
            return 2;
        }
    };
    let reader = pre.into_chain();
    let mut frames = StreamFrames::new(reader, wh, binding);
    let identity = seat.identity();
    let server_peer = match PeerId::new(peer.seat_id.clone().into_bytes()) {
        Ok(p) => p,
        Err(_) => return 2,
    };
    let server_pin = match Pin::from_hex(peer.pin.trim()) {
        Ok(p) => p,
        Err(_) => return 2,
    };
    let est = connect(&mut frames, &identity, &PeerId::anonymous(), &server_peer, &server_pin).await;
    if let Err(e) = est {
        println!("{}", serde_json::json!({"ok": false, "bind": "refused",
            "error": format!("{e:?}")}));
        st.receipt("walkie-bind-refused", serde_json::json!({
            "seat": seat.card.seat_id, "peer": peer.seat_id, "result": "refused"}));
        return 3;
    }
    st.receipt("walkie-bind", serde_json::json!({
        "seat": seat.card.seat_id, "peer": peer.seat_id, "pin": peer.pin,
        "channel_value": "dual", "result": "ok"}));

    let (r, mut w) = frames.into_parts();
    let mut br = BufReader::new(r);
    let call_id = format!(
        "{}-{}-{}-{}",
        seat.card.seat_id,
        peer.seat_id,
        now_unix(),
        hexs(&rand_bytes(3))
    );
    let _ = write_line(&mut w, &serde_json::json!({
        "type": "call.open", "call_id": call_id, "media": ["voice"]})
        .to_string()).await;
    // ceremony: challenge → presentation
    let ch_msg = match read_json_line(&mut br).await {
        Ok(m) => m,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    if ch_msg["type"].as_str() == Some("call.refused") {
        println!("{}", serde_json::json!({"ok": false, "call": "refused",
            "reason": ch_msg["reason"]}));
        return 3;
    }
    let ch_bytes = unhex(ch_msg["challenge"].as_str().unwrap_or(""));
    let challenge: [u8; 32] = match ch_bytes.try_into() {
        Ok(c) => c,
        Err(_) => return 2,
    };
    let own_factors = seat_factors(&seat.card.seat_id);
    let pop = match prove_possession(&seat.dsa_seed, &seat.card.seat_id, &own_factors, &challenge) {
        Ok(p) => p,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": format!("pop: {e}")}));
            return 2;
        }
    };
    let _ = write_line(&mut w, &serde_json::json!({
        "type": "ceremony.presentation", "principal": seat.card.seat_id,
        "pop": hexs(&pop)})
        .to_string()).await;
    let ready = match read_json_line(&mut br).await {
        Ok(m) => m,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    if ready["type"].as_str() != Some("call.ready") {
        println!("{}", serde_json::json!({"ok": false, "call": "refused",
            "reason": ready["reason"]}));
        return 3;
    }
    let channel_hex = ready["channel"].as_str().unwrap_or("").to_string();

    // send own bursts
    let _ = std::fs::create_dir_all(&args.recv_dir);
    let mut sent_bursts = 0u64;
    let mut sent_frames = 0u64;
    for path in &args.send_pcm {
        let pcm = match std::fs::read(path) {
            Ok(p) => p,
            Err(_) => continue,
        };
        sent_bursts += 1;
        let frames = split_frames(&pcm);
        let sha = sha256_hex(&pcm);
        let _ = write_line(&mut w, &serde_json::json!({
            "type": "burst.begin", "burst": sent_bursts,
            "from": seat.card.seat_id, "frames": frames.len(),
            "rate": RATE, "format": "s16le", "channels": 1})
            .to_string()).await;
        for (i, f) in frames.iter().enumerate() {
            let _ = write_line(&mut w, &serde_json::json!({
                "type": "burst.frame", "burst": sent_bursts, "i": i,
                "pcm_b64": base64::engine::general_purpose::STANDARD.encode(f)})
                .to_string()).await;
        }
        sent_frames += frames.len() as u64;
        let _ = write_line(&mut w, &serde_json::json!({
            "type": "burst.end", "burst": sent_bursts,
            "pcm_sha256": sha, "pcm_bytes": pcm.len()})
            .to_string()).await;
        let rcpt = read_json_line(&mut br).await;
        if let Ok(rc) = rcpt {
            if rc["type"].as_str() != Some("burst.receipt") {
                println!("{}", serde_json::json!({"ok": false,
                    "error": "burst not receipted", "got": rc}));
                return 2;
            }
        }
    }
    let _ = write_line(&mut w, &serde_json::json!({"type": "bursts.done"}).to_string()).await;

    // receive host bursts until host bursts.done
    let mut recv_bursts = 0u64;
    let mut recv_frames = 0u64;
    loop {
        let msg = match read_json_line(&mut br).await {
            Ok(m) => m,
            Err(_) => break,
        };
        match msg["type"].as_str().unwrap_or("") {
            "burst.begin" => {
                let burst_no = msg["burst"].as_u64().unwrap_or(0);
                let n_frames = msg["frames"].as_u64().unwrap_or(0) as usize;
                let mut pcm: Vec<u8> = Vec::new();
                let mut got = 0usize;
                while got < n_frames {
                    let fm = match read_json_line(&mut br).await {
                        Ok(m) => m,
                        Err(_) => break,
                    };
                    if fm["type"].as_str() != Some("burst.frame") {
                        break;
                    }
                    let raw = base64::engine::general_purpose::STANDARD
                        .decode(fm["pcm_b64"].as_str().unwrap_or(""))
                        .unwrap_or_default();
                    pcm.extend_from_slice(&raw);
                    got += 1;
                }
                let end = read_json_line(&mut br).await.unwrap_or_default();
                let sha = sha256_hex(&pcm);
                if end["pcm_sha256"].as_str().unwrap_or("") != sha {
                    println!("{}", serde_json::json!({"ok": false,
                        "error": "received burst sha mismatch"}));
                    return 2;
                }
                recv_bursts += 1;
                recv_frames += got as u64;
                let stem = format!("{call_id}-burst{burst_no}");
                let _ = std::fs::write(args.recv_dir.join(format!("{stem}.pcm")), &pcm);
                let _ = std::fs::write(args.recv_dir.join(format!("{stem}.wav")), wav_bytes(&pcm));
            }
            "bursts.done" => break,
            _ => {}
        }
    }

    let _ = write_line(&mut w, &serde_json::json!({"type": "call.close"}).to_string()).await;
    let closed = read_json_line(&mut br).await.unwrap_or_default();
    let verify = closed["verify"].as_str().unwrap_or("unknown").to_string();
    st.receipt("walkie-call-close", serde_json::json!({
        "call": call_id, "caller": seat.card.seat_id, "host": peer.seat_id,
        "verify": verify, "sent_frames": sent_frames,
        "received_frames": recv_frames}));
    println!(
        "{}",
        serde_json::json!({
            "ok": true, "verb": "call", "call": call_id,
            "bind": "ok", "channel": channel_hex,
            "sent_bursts": sent_bursts, "sent_frames": sent_frames,
            "received_bursts": recv_bursts, "received_frames": recv_frames,
            "verify": verify, "closed": closed})
    );
    0
}

// ---------------------------------------------------------------- ping / admin

async fn run_ping(addr: &str) -> i32 {
    let stream = match TcpStream::connect(addr).await {
        Ok(s) => s,
        Err(e) => {
            println!("{}", serde_json::json!({"reachable": false, "addr": addr,
                "error": format!("{e}")}));
            return 3;
        }
    };
    let (rh, mut wh) = tokio::io::split(stream);
    let mut pre = PreReader::new(rh);
    let _ = write_line(&mut wh, &serde_json::json!({
        "type": "hello", "client": {"name": "walkie-ping"}})
        .to_string()).await;
    match pre.read_line().await {
        Ok(Some(l)) => {
            let v: serde_json::Value = serde_json::from_str(&l).unwrap_or_default();
            println!("{}", serde_json::json!({
                "reachable": true, "addr": addr,
                "seat": v["seat"], "pin": v["pin"]}));
            0
        }
        _ => {
            println!("{}", serde_json::json!({"reachable": false, "addr": addr,
                "error": "no welcome"}));
            3
        }
    }
}

fn cmd_init(seat_dir: &Path, seat_id: &str, endpoint: &str) -> i32 {
    if seat_dir.join("card.json").exists() {
        println!("{}", serde_json::json!({"ok": false,
            "error": "seat already initialized (card.json exists); refusing to overwrite an identity"}));
        return 2;
    }
    let _ = std::fs::create_dir_all(seat_dir.join("peers"));
    let _ = std::fs::create_dir_all(seat_dir.join("inbox"));
    let _ = std::fs::create_dir_all(seat_dir.join("outbox"));
    let _ = std::fs::create_dir_all(seat_dir.join("calls"));
    let seed_bytes = rand_bytes(32);
    let mut hybrid_seed = [0u8; 32];
    hybrid_seed.copy_from_slice(&seed_bytes);
    let identity = HybridIdentity::from_seed(&hybrid_seed).expect("identity");
    let public = identity.public();
    let (dsa_seed, dsa_pk) = MlDsa65Signer.generate().expect("dsa keypair");
    let factors = seat_factors(seat_id);
    let card = SeatCard {
        seat_id: seat_id.to_string(),
        endpoint: endpoint.to_string(),
        hybrid_pub: hexs(public.as_bytes()),
        pin: Pin::of(&public).to_hex(),
        dsa_pk: hexs(&dsa_pk),
        factors: factors.factors().iter().map(factor_to_json).collect(),
    };
    if write_file_600(&seat_dir.join("hybrid.seed"), hexs(&hybrid_seed).as_bytes()).is_err()
        || write_file_600(&seat_dir.join("dsa.seed"), hexs(&dsa_seed).as_bytes()).is_err()
    {
        println!("{}", serde_json::json!({"ok": false, "error": "seed write failed"}));
        return 2;
    }
    let card_json = serde_json::to_string_pretty(&card).unwrap();
    if std::fs::write(seat_dir.join("card.json"), card_json + "\n").is_err() {
        println!("{}", serde_json::json!({"ok": false, "error": "card write failed"}));
        return 2;
    }
    println!("{}", serde_json::json!({"ok": true, "verb": "init",
        "seat": seat_id, "pin": card.pin, "endpoint": endpoint,
        "card": seat_dir.join("card.json")}));
    0
}

fn cmd_enroll(seat_dir: &Path, card_path: &Path, state_dir: &Path) -> i32 {
    let seat = match load_seat(seat_dir) {
        Ok(s) => s,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    let card: SeatCard = match std::fs::read_to_string(card_path)
        .map_err(|e| e.to_string())
        .and_then(|t| serde_json::from_str(&t).map_err(|e| e.to_string()))
    {
        Ok(c) => c,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    // the card must be internally true: pin = SHA-384 of the public key
    let pub_bytes = unhex(&card.hybrid_pub);
    let public = match PublicIdentity::from_bytes(&pub_bytes) {
        Ok(p) => p,
        Err(_) => {
            println!("{}", serde_json::json!({"ok": false,
                "error": "card hybrid_pub does not parse"}));
            return 2;
        }
    };
    if Pin::of(&public).to_hex() != card.pin {
        println!("{}", serde_json::json!({"ok": false,
            "error": "card pin does not match its public key — refusing to enroll"}));
        return 2;
    }
    let _ = std::fs::create_dir_all(seat.peers_dir());
    let dest = seat.peers_dir().join(format!("{}.json", card.seat_id));
    let _ = std::fs::write(&dest, serde_json::to_string_pretty(&card).unwrap() + "\n");
    // rebuild the pqbind registry from all enrolled cards
    let reg = MemoryRegistry::new();
    for c in seat.peer_cards() {
        let pb = unhex(&c.hybrid_pub);
        if let Ok(k) = PublicIdentity::from_bytes(&pb) {
            reg.enroll(Enrollment {
                key: k,
                peer_id: PeerId::anonymous(),
                enrolled_at_unix_millis: (now_unix() * 1000) as i64,
            });
        }
    }
    let _ = std::fs::write(seat.dir.join("registry.bin"), reg.encode());
    let st = StateOut { state_dir: state_dir.to_path_buf() };
    st.receipt("walkie-enroll", serde_json::json!({
        "seat": seat.card.seat_id, "peer": card.seat_id, "pin": card.pin,
        "registry_len": reg.len()}));
    println!("{}", serde_json::json!({"ok": true, "verb": "enroll",
        "peer": card.seat_id, "pin": card.pin, "registry_len": reg.len()}));
    0
}

fn cmd_status(seat_dir: &Path) -> i32 {
    let seat = match load_seat(seat_dir) {
        Ok(s) => s,
        Err(e) => {
            println!("{}", serde_json::json!({"ok": false, "error": e}));
            return 2;
        }
    };
    let peers: Vec<serde_json::Value> = seat
        .peer_cards()
        .iter()
        .map(|c| {
            serde_json::json!({"seat_id": c.seat_id, "pin": c.pin,
                "endpoint": c.endpoint})
        })
        .collect();
    println!("{}", serde_json::json!({"ok": true, "verb": "status",
        "seat": seat.card.seat_id, "pin": seat.card.pin,
        "endpoint": seat.card.endpoint,
        "peers": peers, "registry_len": seat.registry().len()}));
    0
}

// ---------------------------------------------------------------- main

fn arg_val(args: &[String], name: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == name).map(|w| w[1].clone())
}

fn arg_all(args: &[String], name: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut i = 0;
    while i + 1 < args.len() {
        if args[i] == name {
            out.push(args[i + 1].clone());
            i += 1;
        }
        i += 1;
    }
    out
}

fn default_state_dir() -> PathBuf {
    let base = std::env::var("XDG_STATE_HOME")
        .unwrap_or_else(|_| format!("{}/.local/state", std::env::var("HOME").unwrap_or_default()));
    PathBuf::from(base).join("omarchy").join("rex")
}

fn main() -> std::process::ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("usage: walkie-core init|card|enroll|serve|call|ping|status ...");
        return std::process::ExitCode::from(2);
    }
    let seat_dir = PathBuf::from(
        arg_val(&args, "--seat-dir").unwrap_or_else(|| "walkie-seat".to_string()),
    );
    let state_dir = arg_val(&args, "--state-dir")
        .map(PathBuf::from)
        .unwrap_or_else(default_state_dir);
    let code = match args[0].as_str() {
        "init" => {
            let seat_id = arg_val(&args, "--seat-id").unwrap_or_default();
            let endpoint = arg_val(&args, "--endpoint").unwrap_or_default();
            if seat_id.is_empty() || endpoint.is_empty() {
                eprintln!("init needs --seat-id and --endpoint");
                return std::process::ExitCode::from(2);
            }
            cmd_init(&seat_dir, &seat_id, &endpoint)
        }
        "card" => match std::fs::read_to_string(seat_dir.join("card.json")) {
            Ok(t) => {
                print!("{t}");
                0
            }
            Err(e) => {
                println!("{}", serde_json::json!({"ok": false, "error": format!("{e}")}));
                2
            }
        },
        "enroll" => {
            let card = arg_val(&args, "--card").unwrap_or_default();
            if card.is_empty() {
                eprintln!("enroll needs --card <path>");
                return std::process::ExitCode::from(2);
            }
            cmd_enroll(&seat_dir, Path::new(&card), &state_dir)
        }
        "status" => cmd_status(&seat_dir),
        "serve" => {
            let listen = arg_val(&args, "--listen")
                .unwrap_or_else(|| "0.0.0.0:8799".to_string());
            let send_pcm = arg_all(&args, "--send").iter().map(PathBuf::from).collect();
            let autoplay = args.iter().any(|a| a == "--autoplay");
            let rt = tokio::runtime::Runtime::new().expect("runtime");
            rt.block_on(run_serve(ServeArgs {
                seat_dir,
                state_dir,
                listen,
                send_pcm,
                autoplay,
            }));
            0
        }
        "call" => {
            let peer = arg_val(&args, "--peer").unwrap_or_default();
            if peer.is_empty() {
                eprintln!("call needs --peer <seat-id>");
                return std::process::ExitCode::from(2);
            }
            let send_pcm = arg_all(&args, "--send").iter().map(PathBuf::from).collect();
            let recv_dir = arg_val(&args, "--recv-dir")
                .map(PathBuf::from)
                .unwrap_or_else(|| seat_dir.join("inbox"));
            let rt = tokio::runtime::Runtime::new().expect("runtime");
            rt.block_on(run_call(CallArgs {
                seat_dir,
                state_dir,
                peer,
                send_pcm,
                recv_dir,
            }))
        }
        "ping" => {
            let addr = arg_val(&args, "--addr").unwrap_or_default();
            if addr.is_empty() {
                eprintln!("ping needs --addr <ip:port>");
                return std::process::ExitCode::from(2);
            }
            let rt = tokio::runtime::Runtime::new().expect("runtime");
            rt.block_on(run_ping(&addr))
        }
        _ => {
            eprintln!("unknown subcommand {}", args[0]);
            2
        }
    };
    std::process::ExitCode::from(code as u8)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_splitting_is_100ms() {
        let pcm = vec![7u8; 3200 * 3 + 100];
        let frames = split_frames(&pcm);
        assert_eq!(frames.len(), 4);
        assert_eq!(frames[0].len(), 3200);
        assert_eq!(frames[3].len(), 100);
        assert_eq!(split_frames(&[]).len(), 0);
    }

    #[test]
    fn dual_value_is_order_sensitive_and_64_wide() {
        let a = [1u8; 32];
        let b = [2u8; 32];
        assert_eq!(dual_value(&a, &b).len(), 64);
        assert_ne!(dual_value(&a, &b), dual_value(&b, &a));
    }

    #[test]
    fn wav_header_is_canonical() {
        let w = wav_bytes(&[0u8; 3200]);
        assert_eq!(&w[0..4], b"RIFF");
        assert_eq!(&w[8..12], b"WAVE");
        assert_eq!(w.len(), 44 + 3200);
        assert_eq!(u32::from_le_bytes(w[40..44].try_into().unwrap()), 3200);
    }

    #[test]
    fn iso_now_shape() {
        let s = iso_now();
        assert_eq!(s.len(), 20);
        assert!(s.ends_with('Z'));
    }
}
