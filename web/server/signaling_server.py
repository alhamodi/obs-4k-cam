#!/usr/bin/env python3
"""Zero-dependency HTTPS/HTTP QR Pairing & Multi-Peer WebRTC Signaling Server for OBS 4K Cam v3.2."""

import base64
import hashlib
import hmac
import http.server
import json
import mimetypes
import os
import re
import secrets
import signal
import socket
import struct
import sys
import threading
import time
import urllib.parse

DEFAULT_PWA_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "pwa"))
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

mimetypes.add_type("application/manifest+json", ".json")
mimetypes.add_type("application/javascript", ".js")
mimetypes.add_type("image/svg+xml", ".svg")


def encode_ws_frame(opcode: int, payload: bytes) -> bytes:
    length = len(payload)
    first = 0x80 | (opcode & 0x0F)
    if length < 126:
        header = struct.pack("!BB", first, length)
    elif length < 65536:
        header = struct.pack("!BBH", first, 126, length)
    else:
        header = struct.pack("!BBQ", first, 127, length)
    return header + payload


class SignalingHubState:
    def __init__(self, pwa_dir: str, admin_token: str, max_reqs_per_min: int = 180, max_auth_fails_per_min: int = 12):
        self.pwa_dir = pwa_dir
        self.admin_token = admin_token
        self.max_reqs_per_min = max_reqs_per_min
        self.max_auth_fails_per_min = max_auth_fails_per_min
        self.lock = threading.Lock()
        self.sessions = {}
        self.rate_buckets = {}
        self.auth_fail_buckets = {}

    def check_rate_limit(self, bucket: dict, ip: str, limit: int) -> bool:
        now = time.time()
        with self.lock:
            hits = [t for t in bucket.get(ip, []) if now - t < 60.0]
            hits.append(now)
            bucket[ip] = hits
            return len(hits) > limit

    def validate_admin(self, provided: str, client_ip: str) -> int:
        if hmac.compare_digest(provided or "", self.admin_token):
            return 200
        if self.check_rate_limit(self.auth_fail_buckets, client_ip, self.max_auth_fails_per_min):
            return 429
        return 401

    def refresh_expiry(self, session: dict) -> None:
        if session["status"] != "revoked" and time.time() > session["expiresAtMs"] / 1000.0 and session["phoneSocket"] is None:
            session["status"] = "expired"

    def public_view(self, s: dict) -> dict:
        self.refresh_expiry(s)
        srt_host = s.get("srtHost") or ""
        srt_deep_link = None
        if srt_host:
            srt_deep_link = (
                f"obs4kcam://pair?host={urllib.parse.quote(srt_host)}"
                f"&port={s['srtPort']}"
                f"&name={urllib.parse.quote(s['cameraName'])}"
                f"&token={urllib.parse.quote(s['token'])}"
            )
        rem_sec = max(0, int(round(s["expiresAtMs"] / 1000.0 - time.time())))
        return {
            "token": s["token"],
            "slotId": s["slotId"],
            "slotNumber": s["slotNumber"],
            "cameraName": s["cameraName"],
            "studioName": s["studioName"],
            "srtHost": srt_host,
            "srtPort": s["srtPort"],
            "expiresAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(s["expiresAtMs"] / 1000.0)),
            "expiresInSeconds": rem_sec,
            "status": s["status"],
            "phoneConnected": s["phoneSocket"] is not None,
            "phoneDeviceName": s.get("phoneDeviceName"),
            "viewerCount": len(s["viewers"]),
            "srtDeepLink": srt_deep_link,
            "iceServers": [
                {"urls": "stun:stun.l.google.com:19302"},
                {"urls": "stun:stun1.l.google.com:19302"},
            ],
        }


def send_ws_json(conn: socket.socket, write_lock: threading.Lock, obj: dict) -> None:
    if conn is None:
        return
    data = encode_ws_frame(0x1, json.dumps(obj).encode("utf-8"))
    with write_lock:
        try:
            conn.sendall(data)
        except OSError:
            pass


def close_ws(conn: socket.socket, write_lock: threading.Lock, code: int = 1000, reason: str = "") -> None:
    if conn is None:
        return
    payload = struct.pack("!H", code) + reason.encode("utf-8")[:100]
    with write_lock:
        try:
            conn.sendall(encode_ws_frame(0x8, payload))
        except OSError:
            pass
        try:
            conn.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            conn.close()
        except OSError:
            pass


def make_handler(hub: SignalingHubState):
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            return

        def send_json(self, code: int, obj: dict):
            raw = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(raw)

        def serve_pwa_file(self, rel_path: str):
            norm = os.path.normpath(rel_path).lstrip("/\\")
            if norm.startswith(".."):
                self.send_json(404, {"error": "Not found"})
                return
            full = os.path.abspath(os.path.join(hub.pwa_dir, norm))
            if not full.startswith(hub.pwa_dir) or not os.path.isfile(full):
                self.send_json(404, {"error": "Not found"})
                return
            mime, _ = mimetypes.guess_type(full)
            mime = mime or "application/octet-stream"
            if mime.startswith("text/") or "javascript" in mime or "json" in mime:
                mime += "; charset=utf-8"
            with open(full, "rb") as f:
                data = f.read()
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store" if full.endswith(".html") else "public, max-age=300")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; connect-src 'self' ws: wss: https:; media-src 'self' blob: mediastream:; img-src 'self' data: blob:;",
            )
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            ip = self.client_address[0]
            if hub.check_rate_limit(hub.rate_buckets, ip, hub.max_reqs_per_min):
                self.send_json(429, {"error": "Rate limit exceeded"})
                return

            parsed = urllib.parse.urlparse(self.path)
            auth = hub.validate_admin(self.headers.get("X-Studio-Auth", ""), ip)
            if auth != 200:
                self.send_json(auth, {"error": "Unauthorized" if auth == 401 else "Too many failed auth attempts"})
                return

            if parsed.path == "/api/sessions":
                length = min(65536, int(self.headers.get("Content-Length", "0") or 0))
                raw = self.rfile.read(length) if length > 0 else b"{}"
                try:
                    body = json.loads(raw.decode("utf-8") or "{}")
                except Exception:
                    self.send_json(400, {"error": "Invalid JSON"})
                    return
                token = secrets.token_urlsafe(24)
                ttl = min(3600, max(60, int(body.get("ttlSeconds", 300))))
                now_ms = int(time.time() * 1000)
                session = {
                    "token": token,
                    "slotId": str(body.get("slotId", "cam-1")),
                    "slotNumber": int(body.get("slotNumber", 1)),
                    "cameraName": str(body.get("cameraName", "Camera 1"))[:64],
                    "studioName": str(body.get("studioName", "OBS 4K Cam Studio"))[:64],
                    "srtHost": str(body.get("srtHost", "")),
                    "srtPort": int(body.get("srtPort", 9000)),
                    "createdAtMs": now_ms,
                    "expiresAtMs": now_ms + ttl * 1000,
                    "status": "waiting",
                    "phoneSocket": None,
                    "phoneWriteLock": threading.Lock(),
                    "phoneDeviceId": None,
                    "phoneDeviceName": None,
                    "viewers": {},
                }
                with hub.lock:
                    hub.sessions[token] = session
                    view = hub.public_view(session)
                view["pairPath"] = f"/pair/{token}"
                view["receiverStudioPath"] = f"/receiver.html?token={token}&role=studio&peerId=wall-{urllib.parse.quote(session['slotId'])}"
                view["receiverObsPath"] = f"/receiver.html?token={token}&role=obs&peerId=obs-{urllib.parse.quote(session['slotId'])}"
                self.send_json(201, view)
                return

            m = re.match(r"^/api/sessions/([A-Za-z0-9_-]+)/revoke$", parsed.path)
            if m:
                tok = m.group(1)
                with hub.lock:
                    s = hub.sessions.get(tok)
                    if not s:
                        self.send_json(404, {"error": "Session not found"})
                        return
                    s["status"] = "revoked"
                    p_sock, p_lock = s["phoneSocket"], s["phoneWriteLock"]
                    s["phoneSocket"] = None
                    viewers = list(s["viewers"].values())
                    s["viewers"].clear()
                if p_sock:
                    close_ws(p_sock, p_lock, 4009, "Session revoked by studio")
                for v in viewers:
                    send_ws_json(v["socket"], v["writeLock"], {"type": "session-revoked"})
                    close_ws(v["socket"], v["writeLock"], 4009, "Session revoked by studio")
                self.send_json(200, {"revoked": True, "token": tok})
                return

            self.send_json(404, {"error": "Unknown endpoint"})

        def do_GET(self):
            ip = self.client_address[0]
            if hub.check_rate_limit(hub.rate_buckets, ip, hub.max_reqs_per_min):
                self.send_json(429, {"error": "Rate limit exceeded"})
                return

            parsed = urllib.parse.urlparse(self.path)
            if parsed.path == "/health":
                self.send_json(200, {"ok": True, "sessions": len(hub.sessions)})
                return

            if parsed.path == "/api/sessions":
                auth = hub.validate_admin(self.headers.get("X-Studio-Auth", ""), ip)
                if auth != 200:
                    self.send_json(auth, {"error": "Unauthorized"})
                    return
                with hub.lock:
                    items = [hub.public_view(s) for s in hub.sessions.values()]
                self.send_json(200, {"sessions": items})
                return

            m = re.match(r"^/api/pair-info/([A-Za-z0-9_-]+)$", parsed.path)
            if m:
                tok = m.group(1)
                with hub.lock:
                    s = hub.sessions.get(tok)
                    if not s:
                        self.send_json(404, {"error": "Invalid or unknown pairing token"})
                        return
                    hub.refresh_expiry(s)
                    if s["status"] in ("revoked", "expired"):
                        self.send_json(410, {"error": f"Pairing token is {s['status']}", "status": s["status"]})
                        return
                    if s["status"] == "waiting":
                        s["status"] = "opened"
                    view = hub.public_view(s)
                self.send_json(200, view)
                return

            if parsed.path == "/ws/signal":
                self.handle_websocket(parsed)
                return

            if parsed.path in ("/", "/index.html"):
                self.serve_pwa_file("index.html")
                return

            if parsed.path == "/pair" or parsed.path.startswith("/pair/"):
                self.serve_pwa_file("pair/index.html")
                return

            self.serve_pwa_file(parsed.path.lstrip("/"))

        def handle_websocket(self, parsed):
            if (self.headers.get("Upgrade") or "").lower() != "websocket":
                self.send_json(400, {"error": "Expected WebSocket upgrade"})
                return
            qs = urllib.parse.parse_qs(parsed.query)
            token = (qs.get("token") or [""])[0]
            role = (qs.get("role") or ["phone"])[0]
            peer_id = (qs.get("peerId") or [f"{role}-{secrets.token_hex(4)}"])[0]
            device_id = (qs.get("deviceId") or [""])[0]
            device_name = (qs.get("deviceName") or [""])[0]
            ws_key = self.headers.get("Sec-WebSocket-Key") or ""

            if not ws_key or role not in ("phone", "studio", "obs"):
                self.send_json(400, {"error": "Invalid WS parameters"})
                return

            with hub.lock:
                session = hub.sessions.get(token)
                if not session:
                    self.send_json(404, {"error": "Session not found"})
                    return
                hub.refresh_expiry(session)
                if session["status"] in ("revoked", "expired"):
                    self.send_json(410, {"error": "Session expired or revoked"})
                    return

            accept = base64.b64encode(hashlib.sha1((ws_key + WS_GUID).encode("utf-8")).digest()).decode("ascii")
            self.send_response(101, "Switching Protocols")
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()

            conn = self.connection
            write_lock = threading.Lock()
            old_sock_to_close = None
            old_lock_to_close = None

            with hub.lock:
                if role == "phone":
                    existing = session["phoneSocket"]
                    if existing is not None:
                        same_dev = bool(device_id and session.get("phoneDeviceId") == device_id)
                        if not same_dev:
                            close_ws(conn, write_lock, 4003, "Session already paired to another camera")
                            return
                        old_sock_to_close = existing
                        old_lock_to_close = session["phoneWriteLock"]
                    session["phoneSocket"] = conn
                    session["phoneWriteLock"] = write_lock
                    if device_id:
                        session["phoneDeviceId"] = device_id
                    if device_name:
                        session["phoneDeviceName"] = device_name[:64]
                    session["status"] = "connecting"
                    viewers_snapshot = list(session["viewers"].values())
                    view = hub.public_view(session)
                else:
                    if peer_id in session["viewers"]:
                        old_sock_to_close = session["viewers"][peer_id]["socket"]
                        old_lock_to_close = session["viewers"][peer_id]["writeLock"]
                    session["viewers"][peer_id] = {"socket": conn, "writeLock": write_lock, "role": role, "peerId": peer_id}
                    p_sock = session["phoneSocket"]
                    p_lock = session["phoneWriteLock"]
                    view = hub.public_view(session)

            if old_sock_to_close:
                close_ws(old_sock_to_close, old_lock_to_close, 4000, "Replaced by reconnect")

            if role == "phone":
                send_ws_json(conn, write_lock, {
                    "type": "welcome",
                    "role": "phone",
                    "peerId": "phone",
                    "studioName": session["studioName"],
                    "cameraName": session["cameraName"],
                    "slotNumber": session["slotNumber"],
                    "iceServers": view["iceServers"],
                })
                for v in viewers_snapshot:
                    send_ws_json(conn, write_lock, {"type": "peer-joined", "role": v["role"], "peerId": v["peerId"]})
                    send_ws_json(v["socket"], v["writeLock"], {
                        "type": "peer-joined",
                        "role": "phone",
                        "peerId": "phone",
                        "deviceName": session.get("phoneDeviceName"),
                    })
            else:
                send_ws_json(conn, write_lock, {
                    "type": "welcome",
                    "role": role,
                    "peerId": peer_id,
                    "phoneOnline": view["phoneConnected"],
                    "iceServers": view["iceServers"],
                })
                if p_sock:
                    send_ws_json(p_sock, p_lock, {"type": "peer-joined", "role": role, "peerId": peer_id})

            # Frame loop
            buf = b""
            try:
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    buf += chunk
                    while len(buf) >= 2:
                        b1, b2 = buf[0], buf[1]
                        opcode = b1 & 0x0F
                        masked = (b2 & 0x80) != 0
                        length = b2 & 0x7F
                        offset = 2
                        if length == 126:
                            if len(buf) < 4:
                                break
                            length = struct.unpack("!H", buf[2:4])[0]
                            offset = 4
                        elif length == 127:
                            if len(buf) < 10:
                                break
                            length = struct.unpack("!Q", buf[2:10])[0]
                            offset = 10
                        if length > 1024 * 1024:
                            close_ws(conn, write_lock, 1009, "Frame too large")
                            return
                        mask_len = 4 if masked else 0
                        if len(buf) < offset + mask_len + length:
                            break
                        mask = buf[offset : offset + 4] if masked else b""
                        offset += mask_len
                        raw_payload = bytearray(buf[offset : offset + length])
                        buf = buf[offset + length :]
                        if masked:
                            for i in range(length):
                                raw_payload[i] ^= mask[i % 4]

                        if opcode == 0x8:
                            return
                        if opcode == 0x9:
                            with write_lock:
                                conn.sendall(encode_ws_frame(0xA, bytes(raw_payload)))
                            continue
                        if opcode not in (0x1, 0x0):
                            continue

                        try:
                            msg = json.loads(raw_payload.decode("utf-8"))
                        except Exception:
                            continue

                        with hub.lock:
                            if role == "phone":
                                if msg.get("type") == "live-state" and msg.get("state"):
                                    session["status"] = str(msg["state"])
                                to_pid = msg.get("toPeerId")
                                if to_pid and to_pid in session["viewers"]:
                                    t = session["viewers"][to_pid]
                                    targets = [(t["socket"], t["writeLock"])]
                                else:
                                    targets = [(v["socket"], v["writeLock"]) for v in session["viewers"].values()]
                                payload_out = {**msg, "fromRole": "phone", "fromPeerId": "phone"}
                            else:
                                ps = session["phoneSocket"]
                                pl = session["phoneWriteLock"]
                                targets = [(ps, pl)] if ps else []
                                payload_out = {**msg, "fromRole": role, "fromPeerId": peer_id}

                        for tsock, tlock in targets:
                            send_ws_json(tsock, tlock, payload_out)
            except OSError:
                pass
            finally:
                with hub.lock:
                    if role == "phone":
                        if session.get("phoneSocket") is conn:
                            session["phoneSocket"] = None
                            if session["status"] not in ("revoked", "expired"):
                                session["status"] = "disconnected"
                            viewers_left = list(session["viewers"].values())
                        else:
                            viewers_left = []
                    else:
                        cur = session["viewers"].get(peer_id)
                        if cur and cur["socket"] is conn:
                            session["viewers"].pop(peer_id, None)
                            p_s = session.get("phoneSocket")
                            p_l = session.get("phoneWriteLock")
                        else:
                            p_s = None
                            p_l = None
                if role == "phone":
                    for v in viewers_left:
                        send_ws_json(v["socket"], v["writeLock"], {"type": "peer-left", "role": "phone", "peerId": "phone"})
                elif p_s:
                    send_ws_json(p_s, p_l, {"type": "peer-left", "role": role, "peerId": peer_id})
                try:
                    conn.close()
                except OSError:
                    pass

    return Handler


def start_server(host: str = "127.0.0.1", port: int = 9440, pwa_dir: str = DEFAULT_PWA_DIR, admin_token: str = None, max_reqs_per_min: int = 180):
    token = admin_token or os.environ.get("STUDIO_ADMIN_TOKEN") or secrets.token_urlsafe(24)
    hub = SignalingHubState(pwa_dir=pwa_dir, admin_token=token, max_reqs_per_min=max_reqs_per_min)
    httpd = http.server.ThreadingHTTPServer((host, port), make_handler(hub))
    httpd.daemon_threads = True
    actual_port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    return httpd, hub, actual_port


if __name__ == "__main__":
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "9440"))
    httpd, hub, actual_port = start_server(host=host, port=port)
    sys.stdout.write(json.dumps({"ready": True, "host": host, "port": actual_port, "adminToken": hub.admin_token}) + "\n")
    sys.stdout.flush()

    stop_event = threading.Event()
    initial_ppid = os.getppid()
    watch_parent = initial_ppid > 1

    def _stop(_sig, _frame):
        stop_event.set()
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    while not stop_event.wait(1.0):
        if watch_parent and os.getppid() != initial_ppid:
            break

    httpd.shutdown()
    httpd.server_close()
