// A WebSocket client over a unix stream, carrying just the
// rex.control.v1 dialect: one HTTP upgrade handshake, masked text
// frames out, (unmasked) text/binary frames in, ping -> pong,
// fragmentation reassembly. No extensions are offered, so the
// server never selects permessage-deflate and frames arrive plain.
//
// SHA-1 and base64 live here too (the handshake needs both); each
// is small and pinned by the standard test vectors below.

use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::time::Duration;

#[derive(Debug)]
pub enum WsError {
    Io(std::io::Error),
    Protocol(String),
}

impl From<std::io::Error> for WsError {
    fn from(err: std::io::Error) -> Self {
        WsError::Io(err)
    }
}

impl std::fmt::Display for WsError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            WsError::Io(err) => write!(f, "io: {}", err),
            WsError::Protocol(msg) => write!(f, "protocol: {}", msg),
        }
    }
}

const WS_GUID: &str = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
// The server's welcome advertises max_message_bytes 1048576; the
// read cap leaves generous headroom for terminal screens while
// still bounding a hostile or broken peer.
const MAX_MESSAGE: usize = 16 * 1024 * 1024;

pub struct WsClient {
    stream: UnixStream,
    buf: Vec<u8>,
    mask_rng: u64,
}

impl WsClient {
    /// Connect to the unix socket and perform the upgrade
    /// handshake for `path` with the given subprotocol.
    pub fn connect(socket_path: &str, path: &str, subprotocol: &str) -> Result<WsClient, WsError> {
        let mut stream = UnixStream::connect(socket_path)?;
        stream.set_read_timeout(Some(Duration::from_secs(20)))?;
        stream.set_write_timeout(Some(Duration::from_secs(20)))?;

        let mut rng = seed_rng();
        let mut key_bytes = [0u8; 16];
        for b in key_bytes.iter_mut() {
            rng = xorshift(rng);
            *b = (rng >> 32) as u8;
        }
        let key = base64_encode(&key_bytes);
        let request = format!(
            "GET {path} HTTP/1.1\r\nHost: rex\r\nUpgrade: websocket\r\n\
             Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n\
             Sec-WebSocket-Version: 13\r\n\
             Sec-WebSocket-Protocol: {subprotocol}\r\n\r\n",
            path = path,
            key = key,
            subprotocol = subprotocol
        );
        stream.write_all(request.as_bytes())?;

        // Read the response head, bounded.
        let mut head = Vec::new();
        let mut byte = [0u8; 1];
        while !head.ends_with(b"\r\n\r\n") {
            if head.len() > 65536 {
                return Err(WsError::Protocol("handshake response too large".into()));
            }
            let n = stream.read(&mut byte)?;
            if n == 0 {
                return Err(WsError::Protocol("eof during handshake".into()));
            }
            head.push(byte[0]);
        }
        let head_text = String::from_utf8_lossy(&head);
        let status_line = head_text.lines().next().unwrap_or("");
        if !status_line.contains("101") {
            return Err(WsError::Protocol(format!(
                "handshake refused: {}",
                status_line.trim()
            )));
        }
        let expected = base64_encode(&sha1(
            format!("{}{}", key, WS_GUID).as_bytes(),
        ));
        let mut accept_ok = false;
        for line in head_text.lines() {
            let lower = line.to_ascii_lowercase();
            if lower.starts_with("sec-websocket-accept:") {
                let value = line.splitn(2, ':').nth(1).unwrap_or("").trim();
                accept_ok = value == expected;
            }
        }
        if !accept_ok {
            return Err(WsError::Protocol(
                "handshake accept key mismatch".into(),
            ));
        }
        Ok(WsClient { stream, buf: Vec::new(), mask_rng: rng })
    }

    pub fn send_text(&mut self, text: &str) -> Result<(), WsError> {
        self.send_frame(0x1, text.as_bytes())
    }

    fn send_frame(&mut self, opcode: u8, payload: &[u8]) -> Result<(), WsError> {
        self.mask_rng = xorshift(self.mask_rng);
        let r = self.mask_rng;
        let mask = [(r >> 40) as u8, (r >> 32) as u8, (r >> 24) as u8, (r >> 16) as u8];
        let len = payload.len();
        let mut frame = Vec::with_capacity(len + 14);
        frame.push(0x80 | opcode);
        if len < 126 {
            frame.push(0x80 | len as u8);
        } else if len < 65536 {
            frame.push(0x80 | 126);
            frame.extend_from_slice(&(len as u16).to_be_bytes());
        } else {
            frame.push(0x80 | 127);
            frame.extend_from_slice(&(len as u64).to_be_bytes());
        }
        frame.extend_from_slice(&mask);
        for (i, b) in payload.iter().enumerate() {
            frame.push(b ^ mask[i % 4]);
        }
        self.stream.write_all(&frame)?;
        Ok(())
    }

    fn read_exact(&mut self, n: usize) -> Result<Vec<u8>, WsError> {
        while self.buf.len() < n {
            let mut chunk = [0u8; 65536];
            let read = self.stream.read(&mut chunk)?;
            if read == 0 {
                return Err(WsError::Protocol("eof from server".into()));
            }
            self.buf.extend_from_slice(&chunk[..read]);
        }
        let out = self.buf.drain(..n).collect();
        Ok(out)
    }

    /// Read one complete message (text or binary payload as
    /// bytes). Pings are answered, close is an error, fragmented
    /// messages are reassembled.
    pub fn recv_message(&mut self) -> Result<Vec<u8>, WsError> {
        let mut assembled: Vec<u8> = Vec::new();
        let mut in_fragment = false;
        loop {
            let hdr = self.read_exact(2)?;
            let fin = hdr[0] & 0x80 != 0;
            let opcode = hdr[0] & 0x0f;
            let masked = hdr[1] & 0x80 != 0;
            let mut len = (hdr[1] & 0x7f) as u64;
            if len == 126 {
                let ext = self.read_exact(2)?;
                len = u16::from_be_bytes([ext[0], ext[1]]) as u64;
            } else if len == 127 {
                let ext = self.read_exact(8)?;
                len = u64::from_be_bytes(ext.try_into().unwrap());
            }
            if len as usize > MAX_MESSAGE {
                return Err(WsError::Protocol("message too large".into()));
            }
            let mask = if masked {
                let m = self.read_exact(4)?;
                Some([m[0], m[1], m[2], m[3]])
            } else {
                None
            };
            let mut payload = self.read_exact(len as usize)?;
            if let Some(mask) = mask {
                for (i, b) in payload.iter_mut().enumerate() {
                    *b ^= mask[i % 4];
                }
            }
            match opcode {
                0x9 => {
                    self.send_frame(0xA, &payload)?;
                }
                0xA => {
                    // Pong: nothing to do.
                }
                0x8 => {
                    return Err(WsError::Protocol(format!(
                        "server closed the connection: {}",
                        String::from_utf8_lossy(&payload)
                    )));
                }
                0x0 | 0x1 | 0x2 => {
                    if in_fragment || opcode == 0x0 {
                        assembled.extend_from_slice(&payload);
                        if assembled.len() > MAX_MESSAGE {
                            return Err(WsError::Protocol("message too large".into()));
                        }
                        if fin {
                            return Ok(assembled);
                        }
                        in_fragment = true;
                    } else if fin {
                        return Ok(payload);
                    } else {
                        assembled = payload;
                        in_fragment = true;
                    }
                }
                _ => {
                    return Err(WsError::Protocol(format!(
                        "unknown opcode {}",
                        opcode
                    )));
                }
            }
        }
    }
}

fn seed_rng() -> u64 {
    // Mask randomness needs only unpredictability-lite; seed from
    // the clock and pid. (The mask is an framing artifact, not a
    // security boundary on a local socket.)
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0x9E3779B97F4A7C15);
    now ^ ((std::process::id() as u64) << 32) ^ 0x2545F4914F6CDD1D
}

fn xorshift(mut x: u64) -> u64 {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    x
}

pub fn base64_encode(data: &[u8]) -> String {
    const ALPHA: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | b[2] as u32;
        out.push(ALPHA[(n >> 18) as usize & 63] as char);
        out.push(ALPHA[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 {
            ALPHA[(n >> 6) as usize & 63] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            ALPHA[n as usize & 63] as char
        } else {
            '='
        });
    }
    out
}

pub fn sha1(data: &[u8]) -> [u8; 20] {
    let mut h: [u32; 5] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
    let bit_len = (data.len() as u64) * 8;
    let mut msg = data.to_vec();
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_be_bytes());
    for block in msg.chunks_exact(64) {
        let mut w = [0u32; 80];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([
                block[i * 4],
                block[i * 4 + 1],
                block[i * 4 + 2],
                block[i * 4 + 3],
            ]);
        }
        for i in 16..80 {
            w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotate_left(1);
        }
        let (mut a, mut b, mut c, mut d, mut e) = (h[0], h[1], h[2], h[3], h[4]);
        for i in 0..80 {
            let (f, k) = match i {
                0..=19 => ((b & c) | ((!b) & d), 0x5A827999u32),
                20..=39 => (b ^ c ^ d, 0x6ED9EBA1),
                40..=59 => ((b & c) | (b & d) | (c & d), 0x8F1BBCDC),
                _ => (b ^ c ^ d, 0xCA62C1D6),
            };
            let tmp = a
                .rotate_left(5)
                .wrapping_add(f)
                .wrapping_add(e)
                .wrapping_add(k)
                .wrapping_add(w[i]);
            e = d;
            d = c;
            c = b.rotate_left(30);
            b = a;
            a = tmp;
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
    }
    let mut out = [0u8; 20];
    for (i, word) in h.iter().enumerate() {
        out[i * 4..i * 4 + 4].copy_from_slice(&word.to_be_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sha1_vectors() {
        let hex = |bytes: [u8; 20]| bytes.iter().map(|b| format!("{:02x}", b)).collect::<String>();
        assert_eq!(hex(sha1(b"")), "da39a3ee5e6b4b0d3255bfef95601890afd80709");
        assert_eq!(
            hex(sha1(b"abc")),
            "a9993e364706816aba3e25717850c26c9cd0d89d"
        );
        assert_eq!(
            hex(sha1(b"The quick brown fox jumps over the lazy dog")),
            "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12"
        );
    }

    #[test]
    fn base64_vectors() {
        assert_eq!(base64_encode(b""), "");
        assert_eq!(base64_encode(b"f"), "Zg==");
        assert_eq!(base64_encode(b"fo"), "Zm8=");
        assert_eq!(base64_encode(b"foo"), "Zm9v");
        assert_eq!(base64_encode(b"foobarbaz"), "Zm9vYmFyYmF6");
    }

    #[test]
    fn websocket_accept_matches_rfc6455() {
        // The RFC 6455 example: key "dGhlIHNhbXBsZSBub25jZQ==" ->
        // accept "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=".
        let accept = base64_encode(&sha1(
            format!("{}{}", "dGhlIHNhbXBsZSBub25jZQ==", WS_GUID).as_bytes(),
        ));
        assert_eq!(accept, "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
    }
}
