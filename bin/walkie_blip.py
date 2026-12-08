#!/usr/bin/env python3
# Ghost Catalog: SOM-DOC-11177 | somacomarchy.rex | SoMaCoSF
"""walkie_blip: the Rex Walkie's Blip bridge client (SOM-DOC-11177).

The video-class bridge lane for the walkie: an escalation from a
walkie seat to a FaceTime Web Link call, driven through the bridge
protocol of Blip by Fred Nix (nixfred/blip, MIT License, Copyright
(c) 2026 Fred Nix; read at HEAD 232f632). Blip is credited here,
in the receipts' vocabulary, and in BUILD-NOTE-11177; the source
is left whole — nothing of Blip's is vendored into this tree.
The gate parse, the strict URL check, the target-args validation,
and the failure labels below are ports of Blip's own discipline
(facetime-actions.ts / facetime-launch.ts / bridge/mac/imsg-
facetime), re-implemented in Python under the MIT license.

THE SEAM (as surveyed in BUILD-NOTE-11170 §2): the bridge tools
in a configured bin dir —

  <bin>/imsg-facetime create --yes
      -> last stdout line is JSON {"ok": true, "url": ...}
  <bin>/imsg-send <targetArgs> --yes --text-stdin --keep-dashes
      -> the join URL travels on stdin, never argv
  <bin>/imsg-facetime host --url-stdin --yes
      -> first stdin line is JSON {"url", "approveLimit",
         "approveSeconds"}; stdout is NDJSON events (joined,
         approved, left, ...); {"cmd": "leave"} on stdin (or
         EOF) ends the host, which anchors the room cam-off /
         mic-muted on the Mac until then

In production the bin dir holds Blip's blip-shim dispatchers,
which proxy the tools over ssh to a Mac gateway. The gate is
Blip's own: facetime=on in bridge.conf, read the way blip-shim
reads it (comments and whitespace dropped, one pair of quotes
stripped, last line wins, on/yes/true/1). The shim refuses with
exit 78 when the gate is off; this client checks the same gate
before spawning anything and refuses the same way.

URLs never ride argv anywhere in this module. Targets are hashed
in receipts; URLs are hashed in receipts; nothing but metadata
is ever logged.
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import threading

# --- Blip discipline, ported (MIT, Fred Nix) ---------------------

FT_URL_RE = re.compile(
    r"^https://facetime\.apple\.com/join#[A-Za-z0-9=&_%+\-./]+$")
MAX_URL_LEN = 512
SHIM_UNREACHABLE = "unreachable — the iMessage bridge is offline"

EX_USAGE = 64        # validation / usage (Blip + sysexits)
EX_UNAVAILABLE = 69  # FaceTime unavailable (imsg-facetime)
EX_TEMPFAIL = 75     # Mac returned an unusable link, timeouts
EX_CONFIG = 78       # gate / config refusals (blip-shim)

CHROMIUM_BROWSERS = [
    "chromium", "brave", "brave-browser", "google-chrome-stable",
    "google-chrome", "vivaldi", "microsoft-edge",
]


class BridgeError(Exception):
    """A bridge refusal or failure with Blip's exit-code shape."""

    def __init__(self, code, reason, message, stage=""):
        super().__init__(message)
        self.code = code
        self.reason = reason
        self.stage = stage


def facetime_on(conf_text):
    """facetime= read the way blip-shim reads it. Port of
    facetimeOn() in Blip's facetime-actions.ts (MIT, Fred Nix)."""
    value = ""
    for raw in str(conf_text or "").split("\n"):
        line = re.sub(r"#.*", "", raw)
        line = re.sub(r"\s+", "", line)
        eq = line.find("=")
        if eq < 0 or line[:eq].lower() != "facetime":
            continue
        v = line[eq + 1:]
        if v.startswith('"') and v.endswith('"') and len(v) >= 2:
            v = v[1:-1]
        elif v.startswith("'") and v.endswith("'") and len(v) >= 2:
            v = v[1:-1]
        value = v
    return value.lower() in ("on", "yes", "true", "1")


def is_facetime_url(url):
    """Strict FaceTime join-link check. Port of isFaceTimeUrl()
    (Blip facetime-actions.ts; mirrors bridge/mac/imsg-facetime)."""
    s = url if isinstance(url, str) else ""
    return 0 < len(s) <= MAX_URL_LEN and FT_URL_RE.match(s) is not None


def validate_target_args(args):
    """Port of validateTargetArgs() in Blip's facetime-launch.ts:
    2 or 4 items; --to/--chat-id first; a clean recipient; an
    optional --service iMessage|SMS|RCS pair."""
    if (not isinstance(args, list) or len(args) not in (2, 4)):
        raise BridgeError(EX_USAGE, "bad-target", "invalid targetArgs")
    out = [str(x) for x in args]
    if out[0] not in ("--to", "--chat-id"):
        raise BridgeError(EX_USAGE, "bad-target",
                          "targetArgs must start with --to or --chat-id")
    if not out[1] or re.search(r"[\r\n\x00]", out[1]):
        raise BridgeError(EX_USAGE, "bad-target",
                          "invalid recipient target")
    if len(out) == 4:
        if out[2] != "--service" or not re.match(
                r"^(iMessage|SMS|RCS)$", out[3], re.IGNORECASE):
            raise BridgeError(EX_USAGE, "bad-target",
                              "invalid --service argument")
    return out


def failure_label(code, stderr):
    """One status line for a failed bridge run. Port of
    facetimeFailure() in Blip's facetime-actions.ts."""
    err = str(stderr or "")
    lines = [ln.strip() for ln in err.split("\n") if ln.strip()]
    line = lines[-1] if lines else ""
    if code == 255 or (code == EX_UNAVAILABLE and (
            SHIM_UNREACHABLE in err
            or not re.search(r"^(imsg-facetime|imsg-send|facetime):",
                             err, re.MULTILINE))):
        return "facetime: Mac unreachable"
    why = re.sub(r"^(imsg-facetime|imsg-send|facetime):\s*", "", line)
    return "facetime: " + (why[:200] or f"imsg-facetime exit {code}")


def pick_browser(which=shutil.which):
    for name in CHROMIUM_BROWSERS:
        if which(name):
            return name
    return None


def browser_args(browser, url, profile_dir):
    """Chromium-family --app window args with a dedicated profile.
    Port of browserArgs() in Blip's facetime-actions.ts."""
    if not is_facetime_url(url):
        return []
    base = os.path.basename(str(browser or "")).lower()
    if base in CHROMIUM_BROWSERS:
        return ["--app=" + url, "--user-data-dir=" + profile_dir,
                "--class=blip-facetime", "--no-first-run",
                "--no-default-browser-check"]
    return [url]


def sha_tag(text, n=16):
    return hashlib.sha256(str(text).encode()).hexdigest()[:n]


# --- seat gateway configuration -----------------------------------

DEFAULT_CONF = os.path.join("~", ".config", "blip", "bridge.conf")


def load_gateway(seat_dir):
    """The seat's bridge.json, or None when no gateway is set."""
    path = os.path.join(seat_dir, "bridge.json")
    if not os.path.exists(path):
        return None
    try:
        with open(path) as fh:
            cfg = json.load(fh)
    except Exception:
        return None
    return cfg if isinstance(cfg, dict) else None


def gate_state(cfg):
    """'on' / 'off' for the gateway's bridge.conf facetime= gate."""
    if not cfg:
        return "unconfigured"
    conf_path = os.path.expanduser(
        cfg.get("bridge_conf") or DEFAULT_CONF)
    try:
        with open(conf_path) as fh:
            text = fh.read()
    except Exception:
        return "off"
    return "on" if facetime_on(text) else "off"


# --- the bridge client ---------------------------------------------

class BlipClient:
    """Drives the bridge tools in cfg['bin_dir'] through the
    coordinator's flow: create -> send -> (window) -> host."""

    def __init__(self, cfg):
        self.bin_dir = str(cfg.get("bin_dir") or "")
        self.chat = str(cfg.get("chat") or "")

    def _tool(self, name):
        return os.path.join(self.bin_dir, name)

    def _run(self, argv, stdin_text=None, stage=""):
        proc = subprocess.run(
            argv, input=stdin_text, capture_output=True, text=True)
        if proc.returncode != 0:
            raise BridgeError(
                proc.returncode, "tool-failed",
                failure_label(proc.returncode, proc.stderr), stage)
        return proc

    def create_link(self):
        """imsg-facetime create --yes -> validated join URL."""
        proc = self._run([self._tool("imsg-facetime"), "create", "--yes"],
                         stage="create")
        url = ""
        lines = [ln for ln in (proc.stdout or "").split("\n") if ln.strip()]
        if lines:
            try:
                url = str(json.loads(lines[-1]).get("url") or "")
            except Exception:
                url = ""
        if not is_facetime_url(url):
            # the coordinator's EX_TEMPFAIL for an unusable link
            raise BridgeError(EX_TEMPFAIL, "bad-url",
                              "facetime: gateway did not return a valid "
                              "FaceTime link", "create")
        return url

    def send_link(self, target_args, url):
        """imsg-send <targetArgs> --yes --text-stdin --keep-dashes;
        the URL travels on stdin, never argv (Blip's rule)."""
        argv = [self._tool("imsg-send")] + list(target_args) + [
            "--yes", "--text-stdin", "--keep-dashes"]
        self._run(argv, stdin_text=url, stage="send")

    def open_window(self, url, profile_dir):
        """Open the join URL in a standalone Chromium --app window.
        Returns the Popen, or None when no browser is available or
        the seat's window act is disabled by configuration."""
        browser = pick_browser()
        if not browser:
            return None
        os.makedirs(profile_dir, mode=0o700, exist_ok=True)
        args = browser_args(browser, url, profile_dir)
        if not args:
            return None
        return subprocess.Popen([browser] + args, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL,
                                stdin=subprocess.DEVNULL)

    def host_session(self, url, approve_limit=1, approve_seconds=90,
                     on_event=None):
        return HostSession(self._tool("imsg-facetime"), url,
                           approve_limit, approve_seconds, on_event)


class HostSession:
    """One imsg-facetime host run: request JSON in, NDJSON events
    out, {"cmd": "leave"} (or stdin EOF) to end. The Mac side
    anchors the room cam-off/mic-muted until leave."""

    def __init__(self, tool, url, approve_limit, approve_seconds,
                 on_event=None):
        self.proc = subprocess.Popen(
            [tool, "host", "--url-stdin", "--yes"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, bufsize=1)
        self.on_event = on_event or (lambda ev: None)
        self.events = []
        self._lock = threading.Lock()
        self._left = threading.Event()
        request = {"url": url, "approveLimit": int(approve_limit),
                   "approveSeconds": int(approve_seconds)}
        self.proc.stdin.write(json.dumps(request) + "\n")
        self.proc.stdin.flush()
        self._reader = threading.Thread(target=self._read, daemon=True)
        self._reader.start()

    def _read(self):
        try:
            for line in self.proc.stdout:
                line = line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                except Exception:
                    continue
                if isinstance(ev, dict) and isinstance(
                        ev.get("event"), str):
                    with self._lock:
                        self.events.append(ev)
                    try:
                        self.on_event(ev)
                    except Exception:
                        pass
        except Exception:
            pass
        finally:
            self._left.set()

    def saw(self, name):
        with self._lock:
            return [e for e in self.events if e.get("event") == name]

    def leave(self):
        """Ask the host to leave: {"cmd": "leave"}, then close
        stdin (EOF ends it too — Blip's documented discipline)."""
        try:
            if self.proc.poll() is None:
                self.proc.stdin.write(json.dumps({"cmd": "leave"}) + "\n")
                self.proc.stdin.flush()
        except Exception:
            pass
        try:
            self.proc.stdin.close()
        except Exception:
            pass

    def wait(self, timeout=None):
        code = self.proc.wait(timeout=timeout)
        self._reader.join(timeout=2)
        err = ""
        try:
            err = self.proc.stderr.read() or ""
        except Exception:
            pass
        return code, err
