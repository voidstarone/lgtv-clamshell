#!/usr/bin/python3
"""Minimal LG webOS client (standard library only).

Normally called by tv-clamshell.sh, which takes IP and INPUT from its settings.

tv-input.py KEYFILE pair IP INPUT     pair once (accept the prompt on the TV), save KEYFILE
tv-input.py KEYFILE status IP INPUT   show inputs and current app
tv-input.py KEYFILE switch IP INPUT   switch the TV to INPUT
"""
import base64, hashlib, json, os, socket, ssl, struct, sys, time

PERMISSIONS = ["LAUNCH", "CONTROL_INPUT_TV", "READ_INPUT_DEVICE_LIST",
               "READ_RUNNING_APPS", "READ_APP_STATUS"]


class TV:
    def __init__(self, ip, fingerprint=None):
        # The TV's certificate is not publicly trusted, so pin the one seen at pairing.
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        raw = socket.create_connection((ip, 3001), 5)
        self.s = ctx.wrap_socket(raw)
        self.fingerprint = hashlib.sha256(self.s.getpeercert(True)).hexdigest()
        if fingerprint and fingerprint != self.fingerprint:
            raise RuntimeError("TV certificate changed; pair again if this is expected")
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET / HTTP/1.1\r\nHost: {ip}:3001\r\nUpgrade: websocket\r\n"
                        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        self.f = self.s.makefile("rb")
        status = self.f.readline()
        if b" 101 " not in status:
            raise RuntimeError(f"unexpected reply: {status!r}")
        while self.f.readline().strip():
            pass
        self.n = 0

    def _frame(self, op, data):
        mask = os.urandom(4)
        size = len(data)
        head = bytes([0x80 | op])
        if size < 126:
            head += bytes([0x80 | size])
        else:
            head += bytes([0x80 | 126]) + struct.pack(">H", size)
        self.s.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def _exact(self, n):
        data = self.f.read(n)
        if len(data) != n:
            raise RuntimeError("TV closed the connection")
        return data

    def recv(self):
        message = b""
        while True:
            a, b = self._exact(2)
            size = b & 127
            if size == 126:
                size = struct.unpack(">H", self._exact(2))[0]
            elif size == 127:
                size = struct.unpack(">Q", self._exact(8))[0]
            if size > 4_000_000:
                raise RuntimeError("reply too large")
            data = self._exact(size)
            op = a & 15
            if op == 8:
                raise RuntimeError("TV closed the connection")
            if op == 9:
                self._frame(10, data)
            elif op in (0, 1, 2):
                message += data
                if a & 0x80:
                    return json.loads(message)

    def register(self, client_key=None, wait=8):
        payload = {"forcePairing": False, "pairingType": "PROMPT",
                   "manifest": {"manifestVersion": 1, "permissions": PERMISSIONS}}
        if client_key:
            payload["client-key"] = client_key
        self._frame(1, json.dumps({"type": "register", "id": "reg", "payload": payload}).encode())
        end = time.time() + wait
        while time.time() < end:
            self.s.settimeout(max(0.1, end - time.time()))
            r = self.recv()
            if r.get("type") == "registered":
                self.s.settimeout(5)
                return r["payload"]["client-key"]
            if r.get("type") == "error":
                raise RuntimeError(r.get("error"))
            if client_key and r.get("payload", {}).get("pairingType"):
                raise RuntimeError("TV no longer accepts the saved key; pair again")
            print("Waiting: accept the prompt on the TV", flush=True)
        raise RuntimeError("timed out")

    def call(self, uri, payload=None):
        self.n += 1
        i = str(self.n)
        self._frame(1, json.dumps({"type": "request", "id": i, "uri": "ssap://" + uri,
                                   "payload": payload or {}}).encode())
        while True:
            r = self.recv()
            if r.get("id") == i:
                if r.get("type") == "error" or r.get("payload", {}).get("returnValue") is False:
                    raise RuntimeError(r.get("error") or r.get("payload"))
                return r["payload"]


def main():
    path, cmd, ip, inp = sys.argv[1:5]
    if cmd == "pair":
        tv = TV(ip)
        key = tv.register(wait=90)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump({"key": key, "fingerprint": tv.fingerprint}, f)
        print("Paired")
        return
    with open(path) as f:
        c = json.load(f)
    tv = TV(ip, c["fingerprint"])
    tv.register(c["key"])
    if cmd == "switch":
        tv.call("tv/switchInput", {"inputId": inp})
        print("Switched TV to", inp)
    elif cmd == "status":
        for d in tv.call("tv/getExternalInputList").get("devices", []):
            print(d.get("id"), d.get("label"), "connected" if d.get("connected") else "-", d.get("appId"))
        print("Now showing:", tv.call("com.webos.applicationManager/getForegroundAppInfo").get("appId"))
    else:
        raise RuntimeError("unknown command")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, KeyError) as e:
        sys.exit(f"TV input: {type(e).__name__}: {e}")
