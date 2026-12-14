#!/usr/bin/env python3
import base64
import json
import os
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
            return r.status, r.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8")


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
    httpd, hub, port = start_server(port=0, max_reqs_per_min=55)
    base = f"http://127.0.0.1:{port}"
    try:
        # 1. Admin auth enforcement
        code, _ = http_req(f"{base}/api/sessions", method="POST", body={})
        assert code == 401, f"Expected 401, got {code}"

        # 2. Session creation
        code, txt = http_req(
            f"{base}/api/sessions",
            method="POST",
            headers={"Content-Type": "application/json", "X-Studio-Auth": hub.admin_token},
            body={"slotId": "cam-1", "slotNumber": 1, "cameraName": "Pixel 8 Pro", "studioName": "Studio A", "srtHost": "10.0.1.183", "srtPort": 9000, "ttlSeconds": 180},
        )
        assert code == 201, f"Expected 201, got {code}"
        created = json.loads(txt)
        token = created["token"]
        assert len(token) >= 24

        # 3. Pair info + PWA page
        code, ptxt = http_req(f"{base}/api/pair-info/{token}")
        assert code == 200
        info = json.loads(ptxt)
        assert info["cameraName"] == "Pixel 8 Pro"
        assert info["srtDeepLink"].startswith("obs4kcam://pair?")

        code, htxt = http_req(f"{base}/pair/{token}")
        assert code == 200 and "START CAMERA" in htxt

        # 4. Multi-peer WebSocket signaling (Studio + OBS + Phone)
        s_sock, s_rem = open_ws(port, f"/ws/signal?token={token}&role=studio&peerId=wall-cam-1")
        s_box = [s_rem]
        assert ws_recv(s_sock, s_box)[1]["type"] == "welcome"

        o_sock, o_rem = open_ws(port, f"/ws/signal?token={token}&role=obs&peerId=obs-cam-1")
        o_box = [o_rem]
        assert ws_recv(o_sock, o_box)[1]["type"] == "welcome"

        p_sock, p_rem = open_ws(port, f"/ws/signal?token={token}&role=phone&deviceId=dev1&deviceName=Pixel")
        p_box = [p_rem]
        assert ws_recv(p_sock, p_box)[1]["type"] == "welcome"
        pj1 = ws_recv(p_sock, p_box)[1]["peerId"]
        pj2 = ws_recv(p_sock, p_box)[1]["peerId"]
        assert {pj1, pj2} == {"wall-cam-1", "obs-cam-1"}

        # Wait for phone peer-joined notification on OBS viewer, then targeted WebRTC SDP Offer Phone -> OBS
        pj_kind, pj_obs = ws_recv(o_sock, o_box)
        assert pj_kind == "TEXT" and pj_obs["type"] == "peer-joined" and pj_obs["role"] == "phone"
        ws_send(p_sock, {"type": "offer", "toPeerId": "obs-cam-1", "sdp": {"type": "offer", "sdp": "v=0"}})
        t_kind, obs_msg = ws_recv(o_sock, o_box)
        assert t_kind == "TEXT" and obs_msg["type"] == "offer" and obs_msg["sdp"]["sdp"] == "v=0"

        # Unauthorized 2nd phone rejected with 4003
        r_sock, r_rem = open_ws(port, f"/ws/signal?token={token}&role=phone&deviceId=evil2&deviceName=Evil")
        r_box = [r_rem]
        kind, close_code = ws_recv(r_sock, r_box)
        assert kind == "CLOSE" and close_code == 4003, f"Expected close 4003, got {kind} {close_code}"
        r_sock.close()

        # 5. Session revocation
        code, _ = http_req(f"{base}/api/sessions/{token}/revoke", method="POST", headers={"X-Studio-Auth": hub.admin_token})
        assert code == 200
        code, _ = http_req(f"{base}/api/pair-info/{token}")
        assert code == 410, f"Expected 410 after revoke, got {code}"

        s_sock.close()
        o_sock.close()
        p_sock.close()

        # 6. Rate limiting (HTTP 429)
        hit429 = False
        for _ in range(60):
            rc, _ = http_req(f"{base}/health")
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
