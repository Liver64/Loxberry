#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
testmqttgateway_pulse.py - Offline-Test: ein Impuls (Abo mit "Reset") wird
beim späteren Nachsenden nie wiederholt.

Ein Tastendruck, der den Miniserver nicht erreicht hat (Eingang fehlt im
Programm, 404, Miniserver weg), darf später nicht als neuer Druck ankommen -
sonst fährt z. B. ein Garagentor Minuten später von allein. Geprüft werden
alle Wege, auf denen das Gateway gespeicherte Werte erneut sendet:

  - Programmscan: Eingang ist im neuen Programm (fw_apply_scan)
  - 404-Wiederholung (fw_queue_due_retries)
  - "resend all" nach Reconnect und Resend einzelner Eingänge (_process_resend)

Zustände (ohne "Reset") werden weiter mit ihrem Wert nachgesendet.

Braucht weder Broker noch Miniserver; aiomqtt/aiohttp werden bei Bedarf
durch Platzhalter ersetzt.

Aufruf: python3 libs/pythonlib/testing/testmqttgateway_pulse.py [pfad/zu/mqtt_gateway.py]
"""

import asyncio
import importlib.util
import os
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
GATEWAY = (sys.argv[1] if len(sys.argv) > 1
           else os.path.normpath(os.path.join(HERE, "..", "..", "..", "sbin", "mqtt_gateway.py")))


def load_gateway():
	for name in ("aiomqtt", "aiohttp"):
		try:
			__import__(name)
		except ImportError:
			mod = types.ModuleType(name)
			mod.ClientSession = object
			mod.Client = object
			sys.modules[name] = mod
	os.environ.setdefault("LBSCONFIG", tempfile.mkdtemp())
	saved_argv = sys.argv
	sys.argv = [GATEWAY]
	try:
		spec = importlib.util.spec_from_file_location("mqtt_gateway_under_test", GATEWAY)
		gw = importlib.util.module_from_spec(spec)
		spec.loader.exec_module(gw)
	finally:
		sys.argv = saved_argv
	return gw


gw = load_gateway()

failures = 0


def check(name, got, expected):
	global failures
	if got == expected:
		print(f"ok   {name}")
	else:
		failures += 1
		print(f"FAIL {name}: erwartet {expected!r}, bekommen {got!r}")


def setup():
	"""Ein Taster (Reset), ein JSON-Feld mit Reset, ein Zustand."""
	gw._subscriptions[:] = gw.parse_subscriptions({"Subscriptions": [
		{"Id": "warp4/8hdh/automation_action/taster", "Noncached": True, "resetaftersend": True},
		{"Id": "z2m/remote", "Jsonexpand": True, "Json": [
			{"Id": "action", "resetaftersend": True},
			{"Id": "battery"},
		]},
		{"Id": "venus/power"},
	]})
	gw._cache.clear()
	gw._guards.clear()
	gw._default_ms = "1"
	for vi, value in (("warp4_8hdh_automation_action_taster", "1"),
	                  ("z2m_remote_action", "single"),
	                  ("z2m_remote_battery", "87"),
	                  ("venus_power", "1234")):
		gw._cache[vi] = gw.make_cache_entry(value, ["1"])


PULSE = "warp4_8hdh_automation_action_taster"
JSONPULSE = "z2m_remote_action"
STATE = "venus_power"
JSONSTATE = "z2m_remote_battery"


def deferred_value(ms_id, vi):
	tup = gw._guard(ms_id).deferred.get(vi)
	return None if tup is None else tup[0][2]


# 1. Welche Eingänge sind Impulse?
setup()
check("pulse_vi_names", getattr(gw, "pulse_vi_names", lambda s: None)(gw._subscriptions),
      {PULSE, JSONPULSE})

# 2. Programmscan: fehlender Eingang ist jetzt im Programm (der Fall vom Garagentor)
setup()
g = gw._guard("1")
for vi in (PULSE, JSONPULSE, STATE):
	g.vis[vi] = {"state": "missing", "source": "project", "since": 0}
gw.fw_apply_scan({"miniservers": {"1": {"ok": True, "inputs": [
	{"name": PULSE}, {"name": JSONPULSE}, {"name": STATE}]}}})
check("Programmscan: Taster wird nicht wiederholt", deferred_value("1", PULSE), "0")
check("Programmscan: JSON-Impuls wird nicht wiederholt", deferred_value("1", JSONPULSE), "0")
check("Programmscan: Zustand wird nachgesendet", deferred_value("1", STATE), "1234")

# 3. 404-Wiederholung
setup()
g = gw._guard("1")
for vi in (PULSE, STATE):
	g.vis[vi] = {"state": "missing", "source": "404", "since": 0, "retry_at": 0}
gw.fw_queue_due_retries()
check("404-Wiederholung: Taster wird nicht wiederholt", deferred_value("1", PULSE), "0")
check("404-Wiederholung: Zustand wird nachgesendet", deferred_value("1", STATE), "1234")


# 4. resend all (Reconnect) und Resend eines einzelnen Eingangs
async def resend(vi_name):
	gw._ms_queues.clear()
	gw._ms_queues["1"] = asyncio.Queue()
	await gw._process_resend({"type": "resend", "vi_name": vi_name})
	sent = {}
	while not gw._ms_queues["1"].empty():
		job = gw._ms_queues["1"].get_nowait()
		for tup in job["sends"]:
			sent[tup[0]] = tup[2]
	return sent


setup()
sent = asyncio.run(resend(None))
check("resend all: Taster wird nicht wiederholt", sent.get(PULSE), "0")
check("resend all: JSON-Impuls wird nicht wiederholt", sent.get(JSONPULSE), "0")
check("resend all: Zustand wird nachgesendet", sent.get(STATE), "1234")
check("resend all: JSON-Zustand wird nachgesendet", sent.get(JSONSTATE), "87")

setup()
check("Resend einzeln: Taster wird nicht wiederholt", asyncio.run(resend(PULSE)).get(PULSE), "0")

print()
print("Alle Prüfungen bestanden." if failures == 0 else f"{failures} Prüfung(en) fehlgeschlagen.")
sys.exit(1 if failures else 0)
