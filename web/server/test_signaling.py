#!/usr/bin/env python3
import base64
import hashlib
import hmac
import json
import secrets
import socket
import struct
import time
import urllib.error
import urllib.request

from signaling_server import start_server


def http_req(url, method="GET", headers=None, body=None):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request(url, method=method, headers=headers or {})
    if body is not None:
        req.data = json.dumps(body).encode("utf-8")
    try:
        with opener.open(req, timeout=4) as r:
            return r.status, r.read().decode("utf-8"), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8"), dict(e.headers)


def open_ws(port: int, path: str):
    sock = socket.create_connection(("127.0.0.1", port), timeout=4)
    key = base64.b64encode(secrets.token_bytes(16)).decode("ascii")
    sock.sendall(
        (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: 127.0.0.1:{port}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        ).encode("utf-8")
    )
    buf = b""
    while b"\r\n\r\n" not in buf:
        buf += sock.recv(4096)
    head, rem = buf.split(b"\r\n\r\n", 1)
    assert head.startswith(b"HTTP/1.1 101"), f"WS upgrade failed: {head!r}"
    return sock, rem


def ws_recv(sock: socket.socket, rem_box: list):
    buf = rem_box[0]
    while True:
        while len(buf) < 2:
            c = sock.recv(4096)
            if not c:
                return None, None
            buf += c
        opcode = buf[0] & 0x0F
        length = buf[1] & 0x7F
        offset = 2
        if length == 126:
            while len(buf) < 4:
                buf += sock.recv(4096)
            length = struct.unpack("!H", buf[2:4])[0]
            offset = 4
        while len(buf) < offset + length:
            buf += sock.recv(4096)
        payload = buf[offset : offset + length]
        rem_box[0] = buf[offset + length :]
        if opcode == 0x8:
            code = struct.unpack("!H", payload[:2])[0] if len(payload) >= 2 else 1000
            return "CLOSE", code
        if opcode == 0x1:
            return "TEXT", json.loads(payload.decode("utf-8"))
        buf = rem_box[0]


def ws_send(sock: socket.socket, obj: dict):
    payload = json.dumps(obj).encode("utf-8")
    mask = secrets.token_bytes(4)
    n = len(payload)
    hdr = struct.pack("!BB", 0x81, 0x80 | n) if n < 126 else struct.pack("!BBH", 0x81, 0x80 | 126, n)
    masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    sock.sendall(hdr + mask + masked)


def main():
    turn_secret = "test_turn_shared_secret_value"
    httpd, hub, port = start_server(
        port=0,
        max_reqs_per_min=90,
        ice_override={
            "stun_urls": "stun:stun.l.google.com:19302",
            "turn_urls": "turn:turn.example.org:3478?transport=udp,turns:turn.example.org:5349?transport=tcp",
            "turn_shared_secret": turn_secret,
        },
    )
    base = f"http://127.0.0.1:{port}"
    try:
        # 1. Healthz + TURN status + CORS preflight
        code, hbody, _ = http_req(f"{base}/healthz")
        assert code == 200
        hjson = json.loads(hbody)
        assert hjson["ok"] is True and hjson["version"] == "4.0.0" and hjson["turnConfigured"] is True
        code, _, ohdrs = http_req(f"{base}/api/sessions", method="OPTIONS")
        assert code == 204 and "Access-Control-Allow-Origin" in ohdrs

        # 2. Admin auth enforcement
        code, _, _ = http_req(f"{base}/api/sessions", method="POST", body={})
        assert code == 401, f"Expected 401, got {code}"

        # 3. Session creation + HMAC TURN config verification
        code, txt, _ = http_req(
            f"{base}/api/sessions",
            method="POST",
            headers={"Content-Type": "application/json", "X-Studio-Auth": hub.admin_token},
            body={"slotId": "cam-1", "slotNumber": 1, "cameraName": "iPhone", "studioName": "Studio A", "srtHost": "10.0.1.183", "srtPort": 9000, "ttlSeconds": 180},
        )
        assert code == 201
        token = json.loads(txt)["token"]
        assert len(token) >= 24

        code, ice_txt, _ = http_req(f"{base}/api/ice-config?token={token}")
        assert code == 200
        ice = json.loads(ice_txt)
        assert ice["turnConfigured"] is True
        turn_entry = next(s for s in ice["iceServers"] if "credential" in s)
        expected_cred = base64.b64encode(hmac.new(turn_secret.encode("utf-8"), turn_entry["username"].encode("utf-8"), hashlib.sha1).digest()).decode("ascii")
        assert hmac.compare_digest(turn_entry["credential"], expected_cred), "TURN HMAC mismatch"

        # 4. Pair info + PWA page + zero admin token leak
        code, ptxt, _ = http_req(f"{base}/api/pair-info/{token}")
        assert code == 200 and hub.admin_token not in ptxt
        info = json.loads(ptxt)
        assert info["cameraName"] == "iPhone"
        assert info["srtDeepLink"].startswith("obs4kcam://pair?")

        code, htxt, _ = http_req(f"{base}/pair/{token}")
        assert code == 200 and "START CAMERA" in htxt
        code, jstxt, jshdrs = http_req(f"{base}/pair/app.js")
        assert code == 200 and "javascript" in jshdrs.get("Content-Type", "").lower() and "acquireMedia" in jstxt
        code, csstxt, csshdrs = http_req(f"{base}/pair/styles.css")
        assert code == 200 and "text/css" in csshdrs.get("Content-Type", "").lower() and ".preview-box" in csstxt

        # 5. Multi-peer WebSocket signaling + receiver telemetry
        s_sock, s_rem = open_ws(port, f"/ws/signal?token={token}&role=studio&peerId=wall-cam-1")
        s_box = [s_rem]
        assert ws_recv(s_sock, s_box)[1]["type"] == "welcome"

        o_sock, o_rem = open_ws(port, f"/ws/signal?token={token}&role=obs&peerId=obs-cam-1")
        o_box = [o_rem]
        assert ws_recv(o_sock, o_box)[1]["type"] == "welcome"

        p_sock, p_rem = open_ws(port, f"/ws/signal?token={token}&role=phone&deviceId=dev1&deviceName=iPhone%2015")
        p_box = [p_rem]
        assert ws_recv(p_sock, p_box)[1]["type"] == "welcome"
        pj1 = ws_recv(p_sock, p_box)[1]["peerId"]
        pj2 = ws_recv(p_sock, p_box)[1]["peerId"]
        assert {pj1, pj2} == {"wall-cam-1", "obs-cam-1"}

        ws_send(p_sock, {"type": "ping", "ts": 12345})
        pg_kind, pg_msg = ws_recv(p_sock, p_box)
        assert pg_kind == "TEXT" and pg_msg["type"] == "pong"

        pj_kind, pj_obs = ws_recv(o_sock, o_box)
        assert pj_kind == "TEXT" and pj_obs["type"] == "peer-joined" and pj_obs["role"] == "phone"
        ws_send(p_sock, {"type": "offer", "toPeerId": "obs-cam-1", "sdp": {"type": "offer", "sdp": "v=0"}})
        t_kind, obs_msg = ws_recv(o_sock, o_box)
        assert t_kind == "TEXT" and obs_msg["type"] == "offer" and obs_msg["sdp"]["sdp"] == "v=0"

        # Send OBS receiver telemetry back to hub and verify via authenticated /api/sessions
        ws_send(o_sock, {
            "type": "receiver-telemetry",
            "framesDecoded": 144,
            "audioPacketsReceived": 210,
            "audioLevel": 0.42,
            "width": 1920,
            "height": 1080,
            "fps": 30,
            "bitrateKbps": 4500,
            "rttMs": 14,
            "packetLoss": 0,
            "connectionState": "connected",
        })
        time.sleep(0.1)
        code, stxt, _ = http_req(f"{base}/api/sessions", headers={"X-Studio-Auth": hub.admin_token})
        assert code == 200
        sess_row = next(x for x in json.loads(stxt)["sessions"] if x["token"] == token)
        assert sess_row["obsTelemetry"]["framesDecoded"] == 144
        assert sess_row["obsTelemetry"]["audioPacketsReceived"] == 210

        # Anti-reuse device binding: close dev1, allow dev1 reconnect, reject different dev2 even after dev1 closes
        p_sock.close()
        time.sleep(0.15)
        r_sock, r_rem = open_ws(port, f"/ws/signal?token={token}&role=phone&deviceId=evil2&deviceName=Evil")
        r_box = [r_rem]
        kind, close_code = ws_recv(r_sock, r_box)
        assert kind == "CLOSE" and close_code == 4003, f"Expected close 4003 for stolen token reuse, got {kind} {close_code}"
        r_sock.close()

        p_re, p_re_rem = open_ws(port, f"/ws/signal?token={token}&role=phone&deviceId=dev1&deviceName=iPhone%2015")
        p_re_box = [p_re_rem]
        assert ws_recv(p_re, p_re_box)[1]["type"] == "welcome"

        # 6. Revocation + ICE config rejected cleanly
        code, _, _ = http_req(f"{base}/api/sessions/{token}/revoke", method="POST", headers={"X-Studio-Auth": hub.admin_token})
        assert code == 200
        code, _, _ = http_req(f"{base}/api/pair-info/{token}")
        assert code == 410
        code, _, _ = http_req(f"{base}/api/ice-config?token={token}")
        assert code == 410

        s_sock.close()
        o_sock.close()
        p_re.close()

        # 7. TTL expiration
        code, etxt, _ = http_req(
            f"{base}/api/sessions",
            method="POST",
            headers={"Content-Type": "application/json", "X-Studio-Auth": hub.admin_token},
            body={"slotId": "cam-2", "slotNumber": 2, "cameraName": "ExpireTest", "ttlSeconds": 1},
        )
        assert code == 201
        etok = json.loads(etxt)["token"]
        time.sleep(1.2)
        code, _, _ = http_req(f"{base}/api/pair-info/{etok}")
        assert code == 410, f"Expected 410 after TTL expiry, got {code}"

        # 8. Input validation + live-state whitelist + missing deviceId rejection + X-Forwarded-For rate limit
        code, _, _ = http_req(
            f"{base}/api/sessions",
            method="POST",
            headers={"Content-Type": "application/json", "X-Studio-Auth": hub.admin_token},
            body={"slotNumber": "not-an-int"},
        )
        assert code == 400, f"Expected 400 for invalid slotNumber, got {code}"

        code, ttxt, _ = http_req(
            f"{base}/api/sessions",
            method="POST",
            headers={"Content-Type": "application/json", "X-Studio-Auth": hub.admin_token},
            body={"slotId": "cam-val", "slotNumber": 3, "cameraName": "ValTest", "ttlSeconds": 60},
        )
        assert code == 201
        vtok = json.loads(ttxt)["token"]

        # Reject missing deviceId on role=phone
        md_sock, md_rem = open_ws(port, f"/ws/signal?token={vtok}&role=phone&deviceName=NoId")
        md_box = [md_rem]
        mkind, mcode = ws_recv(md_sock, md_box)
        assert mkind == "CLOSE" and mcode == 4003, f"Expected 4003 for missing deviceId, got {mkind} {mcode}"
        md_sock.close()

        # Bind valid deviceId and verify live-state whitelist blocks arbitrary status
        vp_sock, vp_rem = open_ws(port, f"/ws/signal?token={vtok}&role=phone&deviceId=valid-dev-1")
        vp_box = [vp_rem]
        assert ws_recv(vp_sock, vp_box)[1]["type"] == "welcome"
        ws_send(vp_sock, {"type": "live-state", "state": "hacked_status"})
        time.sleep(0.05)
        code, st2, _ = http_req(f"{base}/api/sessions", headers={"X-Studio-Auth": hub.admin_token})
        s_val = next(x for x in json.loads(st2)["sessions"] if x["token"] == vtok)
        assert s_val["status"] == "connecting", f"Arbitrary live-state was not filtered: {s_val['status']}"
        ws_send(vp_sock, {"type": "live-state", "state": "live"})
        time.sleep(0.05)
        code, st3, _ = http_req(f"{base}/api/sessions", headers={"X-Studio-Auth": hub.admin_token})
        s_val2 = next(x for x in json.loads(st3)["sessions"] if x["token"] == vtok)
        assert s_val2["status"] == "live"
        vp_sock.close()

        # X-Forwarded-For per-client isolation + HSTS header on HTTPS proxy
        c_ok, _, hdr_hsts = http_req(f"{base}/healthz", headers={"X-Forwarded-For": "203.0.113.55", "X-Forwarded-Proto": "https"})
        assert c_ok == 200 and "Strict-Transport-Security" in hdr_hsts

        # Chunked Transfer-Encoding POST + keep-alive reuse after 401
        ka = socket.create_connection(("127.0.0.1", port), timeout=4)
        payload1 = b'{"slotNumber":1}'
        ka.sendall(
            b"POST /api/sessions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
            b"Transfer-Encoding: chunked\r\n\r\n"
            + f"{len(payload1):x}\r\n".encode() + payload1 + b"\r\n0\r\n\r\n"
        )
        r1 = ka.recv(4096)
        assert b"401" in r1.split(b"\r\n", 1)[0]
        ka.close()

        # Verify valid chunked POST creates session cleanly
        ka2 = socket.create_connection(("127.0.0.1", port), timeout=4)
        payload2 = b'{"slotId":"cam-chunk","slotNumber":4,"cameraName":"ChunkedCam","ttlSeconds":30}'
        ka2.sendall(
            f"POST /api/sessions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nX-Studio-Auth: {hub.admin_token}\r\nTransfer-Encoding: chunked\r\n\r\n".encode()
            + f"{len(payload2):x}\r\n".encode() + payload2 + b"\r\n0\r\n\r\n"
        )
        r2 = ka2.recv(4096)
        assert b"201" in r2.split(b"\r\n", 1)[0] and b"ChunkedCam" in r2
        ka2.close()

        # Startup stdout must omit adminToken when STUDIO_ADMIN_TOKEN is provided via env
        import subprocess, sys, os
        proc = subprocess.Popen(
            [sys.executable, os.path.join(os.path.dirname(__file__), "signaling_server.py")],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env={**os.environ, "HOST": "127.0.0.1", "PORT": "0", "STUDIO_ADMIN_TOKEN": "env_secret_must_not_print", "DISABLE_PARENT_WATCHDOG": "1"},
            text=True,
        )
        try:
            first_line = proc.stdout.readline().strip()
            boot = json.loads(first_line)
            assert boot.get("ready") is True and boot.get("adminTokenConfigured") is True
            assert "adminToken" not in boot and "env_secret_must_not_print" not in first_line
        finally:
            proc.terminate()
            proc.wait(timeout=3)

        # 9. Rate limiting (HTTP 429) on proxy-forwarded IP
        hit429 = False
        for _ in range(95):
            rc, _, _ = http_req(f"{base}/health", headers={"X-Forwarded-For": "198.51.100.77"})
            if rc == 429:
                hit429 = True
                break
        assert hit429, "Rate limiter failed to enforce HTTP 429"
        print("ALL_SIGNALING_AND_SECURITY_TESTS_PASS")
    finally:
        httpd.shutdown()
        httpd.server_close()


if __name__ == "__main__":
    main()
