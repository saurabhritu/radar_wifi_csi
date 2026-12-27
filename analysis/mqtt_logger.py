#!/usr/bin/env python3
"""Interactive MQTT CSV logger + live human ground-truth labeller for Vaka.

Zero external dependencies (Python 3.9+ stdlib MQTT 3.1.1 over TCP sockets).
Pairs with firmware MQTT-only mode (BLE OFF) for zero radio-switching jitter.

Hotkeys during capture (press key + Enter):
  0 = empty          1 = presence       2 = typing (micro_motion)
  3 = walking        b = breathing      f = fan
  r = recalibrate    s = toggle detect  x = switch device back to BLE mode
  q = quit & close CSV
"""

from __future__ import annotations

import argparse
import csv
import json
import select
import socket
import sys
import time
from pathlib import Path

KEY_LABELS = {
    "0": "truth:empty",
    "1": "truth:presence",
    "2": "truth:typing",
    "3": "truth:walking",
    "b": "truth:breathing",
    "f": "truth:fan",
    "r": "recal",
    "x": "transport:ble",
}

CSV_COLS = [
    "pc_time_s", "ts_us", "truth", "fsm", "ml", "agree", "ml_conf",
    "motion", "micro", "occ", "stab", "bpm",
    "d_breath", "d_micro", "d_macro", "ph_var", "rate_hz", "rssi", "baseline",
]


def _encode_varlen(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n % 128
        n //= 128
        if n > 0:
            b |= 0x80
        out.append(b)
        if n == 0:
            break
    return bytes(out)


def _mstr(s: str) -> bytes:
    raw = s.encode("utf-8")
    return len(raw).to_bytes(2, "big") + raw


def mqtt_connect(sock: socket.socket, client_id: str) -> None:
    body = _mstr("MQTT") + bytes([0x04, 0x02, 0x00, 30]) + _mstr(client_id)
    sock.sendall(bytes([0x10]) + _encode_varlen(len(body)) + body)
    ack = sock.recv(4)
    if len(ack) != 4 or ack[0] != 0x20 or ack[3] != 0x00:
        raise RuntimeError(f"MQTT CONNACK failed: {ack!r}")


def mqtt_subscribe(sock: socket.socket, topic: str, pid: int = 1) -> None:
    body = pid.to_bytes(2, "big") + _mstr(topic) + bytes([0x00])
    sock.sendall(bytes([0x82]) + _encode_varlen(len(body)) + body)


def mqtt_publish(sock: socket.socket, topic: str, payload: str) -> None:
    raw = payload.encode("utf-8")
    body = _mstr(topic) + raw
    sock.sendall(bytes([0x30]) + _encode_varlen(len(body)) + body)


def main() -> int:
    parser = argparse.ArgumentParser(description="Vaka MQTT telemetry CSV logger + truth labeller")
    parser.add_argument("--host", default="test.mosquitto.org", help="MQTT broker host/IP")
    parser.add_argument("--port", type=int, default=1883, help="MQTT broker port")
    parser.add_argument("--prefix", default="vaka", help="Topic prefix (default: vaka)")
    parser.add_argument("--out", type=Path, default=Path("mqtt_session.csv"), help="Output CSV path")
    args = parser.parse_args()

    telem_topic = f"{args.prefix}/telemetry"
    cmd_topic = f"{args.prefix}/cmd"

    sock = socket.create_connection((args.host, args.port), timeout=5.0)
    mqtt_connect(sock, f"vaka-logger-{int(time.time())}")
    mqtt_subscribe(sock, telem_topic)
    print(f"Connected to {args.host}:{args.port} | Logging {telem_topic} -> {args.out}")
    print("Keys (+Enter): 0=empty 1=presence 2=typing 3=walking b=breathing f=fan r=recal x=BLE q=quit")

    args.out.parent.mkdir(parents=True, exist_ok=True)
    buf = bytearray()
    last_ping = time.time()
    count = 0
    detect_on = True

    with args.out.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(CSV_COLS)
        try:
            while True:
                ready, _, _ = select.select([sock, sys.stdin], [], [], 0.5)
                if sys.stdin in ready:
                    line = sys.stdin.readline().strip().lower()
                    if line == "q":
                        break
                    if line == "s":
                        detect_on = not detect_on
                        cmd = f"detect:{1 if detect_on else 0}"
                        mqtt_publish(sock, cmd_topic, cmd)
                        print(f"[CMD] {cmd}")
                    elif line in KEY_LABELS:
                        cmd = KEY_LABELS[line]
                        mqtt_publish(sock, cmd_topic, cmd)
                        print(f"[CMD] {cmd}")
                    elif line.startswith("truth:"):
                        mqtt_publish(sock, cmd_topic, line)
                        print(f"[CMD] {line}")

                if sock in ready:
                    chunk = sock.recv(4096)
                    if not chunk:
                        print("Broker closed connection.")
                        break
                    buf.extend(chunk)
                    while len(buf) >= 2:
                        ptype = buf[0] & 0xF0
                        idx = 1
                        mult = 1
                        rem = 0
                        while True:
                            if idx >= len(buf):
                                break
                            digit = buf[idx]
                            idx += 1
                            rem += (digit & 0x7F) * mult
                            mult *= 128
                            if (digit & 0x80) == 0:
                                break
                        else:
                            break
                        if idx + rem > len(buf):
                            break
                        body = bytes(buf[idx : idx + rem])
                        del buf[: idx + rem]
                        if ptype == 0x30 and len(body) >= 2:
                            tlen = int.from_bytes(body[:2], "big")
                            payload = body[2 + tlen :].decode("utf-8", errors="replace")
                            try:
                                obj = json.loads(payload)
                            except json.JSONDecodeError:
                                continue
                            writer.writerow([time.time(), *[obj.get(k, "") for k in CSV_COLS[1:]]])
                            f.flush()
                            count += 1
                            if count % 4 == 0:
                                print(
                                    f"rows={count:4d} truth={obj.get('truth')} "
                                    f"fsm={obj.get('fsm')} ml={obj.get('ml')} "
                                    f"bpm={obj.get('bpm')} rate={obj.get('rate_hz')}Hz"
                                )

                if time.time() - last_ping >= 15.0:
                    sock.sendall(b"\xC0\x00")
                    last_ping = time.time()
        except KeyboardInterrupt:
            pass
    sock.close()
    print(f"Saved {count} rows -> {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
