"""A stand-in for Pull Web's machine settings API, for simulator tests:
`python3 scripts/stand-in-machine.py 8099`, then launch with
`-PullDebugOrigin http://127.0.0.1:8099`.

PUT /settings and /pre-extraction wait DELAY seconds, then apply the
change (or fail if the file `fail` sits next to this script). A fresh read
of /settings waits READ_DELAY seconds. Every request is logged.
"""
import json, os, sys, time, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
DELAY = float(os.environ.get("DELAY", "3"))
READ_DELAY = float(os.environ.get("READ_DELAY", "0"))
MID = "abcdefghij12345"
lock = threading.Lock()
state = {
    "mode": "StandBy", "steam": False, "level": "Level2", "plumb": True,
    "standby": True, "minutes": 30, "after": "LastBrewing", "early": False, "target": 93.0,
    "pre_mode": "PreBrewing", "prebrew": {"in": 2.0, "out": 1.5}, "preinfusion": {"out": 4.0},
}


def pre():
    return {"mode": state["pre_mode"], "modes": ["PreBrewing", "PreInfusion", "Disabled"],
            "prebrew": dict(state["prebrew"]), "preinfusion": dict(state["preinfusion"]),
            "limits": {"prebrew": {"in": [0, 9], "out": [0, 9]}, "preinfusion": {"out": [0, 9]}},
            "step": 0.1, "error": None, "at": time.time()}


def cloud():
    on = state["mode"] == "BrewingMode"
    return {
        "connected": True,
        "status": {"status": "PoweredOn" if on else "StandBy", "mode": state["mode"],
                   "modes": ["BrewingMode", "StandBy"], "brewing_since": 0, "last_coffee_at": time.time() - 3600},
        "coffee_boiler": {"status": "Ready" if on else "StandBy", "target": state["target"], "min": 85, "max": 100, "step": 0.5},
        "steam_boiler": {"status": "Ready" if on and state["steam"] else "Off", "enabled": state["steam"],
                         "can_switch": True, "level": state["level"], "levels": ["Level1", "Level2", "Level3"]},
        "backflush": {"status": "Off", "last_started_at": time.time() - 86400 * 3},
        "plumb_in": {"on": state["plumb"]},
        "smart_standby": {"enabled": state["standby"], "minutes": state["minutes"], "min": 10, "max": 240,
                          "after": state["after"], "afters": ["PowerOn", "LastBrewing"]},
        "early_start": {"enabled": state["early"]},
        "wake_ups": {"steam_supported": True, "schedules": []},
        "firmware": [{"part": "Machine", "version": "v5.2.3"}],
        "auto_update": True, "wifi_rssi": -54, "counters": {"coffees": 1234, "flushes": 456},
        "at": time.time(), "details_at": time.time(),
    }


def machine():
    return {"id": MID, "name": "Linea Micra", "model": "Linea Micra", "serial": "MR012345",
            "has_ble_token": False, "lm_username": "owner@example.invalid", "cloud": cloud(),
            "pre_extraction": None}


class H(BaseHTTPRequestHandler):
    def send(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def route(self, method):
        path = self.path.split("?")[0]
        body = {}
        if method in ("PUT", "POST", "PATCH"):
            n = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(n) or b"{}") if n else {}
        print(time.strftime("%H:%M:%S"), method, self.path, json.dumps(body) if body else "", flush=True)
        if path == "/api/v1/me":
            return self.send(200, {"device_id": "debug", "kind": "phone"})
        if path == "/api/v1/machines":
            return self.send(200, [machine()])
        if path == f"/api/v1/machines/{MID}/settings":
            if method == "GET" and "fresh=true" in self.path:
                time.sleep(READ_DELAY)
            if method == "PUT":
                time.sleep(DELAY)
                if os.path.exists(os.path.join(HERE, "fail")):
                    return self.send(502, {"error": "timeout"})
                with lock:
                    if "power" in body: state["mode"] = "BrewingMode" if body["power"] else "StandBy"
                    if "steam" in body: state["steam"] = body["steam"]
                    if "steam_level" in body: state["level"] = body["steam_level"]
                    if "plumb_in" in body: state["plumb"] = body["plumb_in"]
                    if "early_start" in body: state["early"] = body["early_start"]
                    if "coffee_target" in body: state["target"] = body["coffee_target"]
                    ss = body.get("smart_standby") or {}
                    if "enabled" in ss: state["standby"] = ss["enabled"]
                    if "minutes" in ss: state["minutes"] = ss["minutes"]
                    if "after" in ss: state["after"] = ss["after"]
            return self.send(200, cloud())
        if path == f"/api/v1/machines/{MID}/pre-extraction":
            if method == "PUT":
                time.sleep(DELAY)
                if os.path.exists(os.path.join(HERE, "fail")):
                    return self.send(502, {"error": "timeout"})
                with lock:
                    if "mode" in body: state["pre_mode"] = body["mode"]
                    for group in ("prebrew", "preinfusion"):
                        for key, value in (body.get(group) or {}).items():
                            state[group][key] = value
            return self.send(200, pre())
        if path == f"/api/v1/machines/{MID}/care":
            return self.send(200, {"unit": "shots", "backflush_every": 40, "detergent_every": 200,
                                   "due": {"backflush": {"due": False, "left": 12, "unit": "shots"},
                                           "detergent": {"due": True, "left": 0, "unit": "shots"}},
                                   "log": [{"id": "c1", "kind": "backflush", "at": time.time() - 86400, "source": "app", "note": None}]})
        if path == "/api/v1/settings":
            return self.send(200, {"time_zone": "Europe/Vienna", "rest_windows": {}})
        return self.send(404, {"error": "not_found"})

    def do_GET(self): self.route("GET")
    def do_PUT(self): self.route("PUT")
    def do_POST(self): self.route("POST")
    def do_PATCH(self): self.route("PATCH")
    def log_message(self, *a): pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8099), H).serve_forever()
