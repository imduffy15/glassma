#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["websockets==16.0"]
# ///
"""A pretend Music Assistant server with Home Assistant sign-in, for UI tests and screenshots.

Any sign-in works. GET /drop cuts every open WebSocket, like iOS does to a suspended app.
"""
import asyncio, json, struct, zlib
from urllib.parse import urlparse

from websockets.asyncio.server import serve
from websockets.datastructures import Headers
from websockets.http11 import Response

HOST, PORT = "127.0.0.1", 18095
BASE = f"http://{HOST}:{PORT}"
TOKEN = "demo-token"
sockets = set()
events = set()


def cover(seed):
    """A two-colour diagonal gradient PNG."""
    palette = [((255, 176, 59), (178, 58, 72)), ((64, 145, 140), (24, 42, 74)), ((233, 196, 106), (42, 100, 80)),
               ((214, 93, 122), (62, 38, 92)), ((120, 170, 220), (40, 50, 110)), ((236, 130, 80), (70, 30, 50))]
    a, b = palette[seed % len(palette)]
    n = 300
    rows = bytearray()
    for y in range(n):
        rows.append(0)
        for x in range(n):
            t = (x + y) / (2 * n)
            ring = 0.85 if ((x - 210) ** 2 + (y - 100) ** 2) ** 0.5 % 60 < 30 else 1
            rows += bytes(int((a[i] * (1 - t) + b[i] * t) * ring) for i in range(3))
    chunk = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b""))


def item(kind, name, seed, artist=None):
    image = {"type": "thumb", "path": f"{BASE}/art/{seed}.png", "provider": "demo", "remotely_accessible": True}
    d = {"item_id": f"{kind}{seed}", "provider": "library", "name": name, "media_type": kind,
         "uri": f"library://{kind}/{seed}", "image": image, "metadata": {"images": [image]}}
    if artist:
        d["artists"] = [{"item_id": "1", "name": artist, "uri": "library://artist/1"}]
    return d


LIBRARY = {
    "playlists": [item("playlist", n, i) for i, n in enumerate(
        ["Morning Walk", "Sunday Kitchen", "Deep Focus", "Coastal Drive", "Late Trains", "Rain on Glass"])],
    "tracks": [item("track", n, i, a) for i, (n, a) in enumerate(
        [("Paper Lanterns", "Mara Holt"), ("Low Tide", "The Quay"), ("Amber Hour", "Odd Weather")])],
    "albums": [item("album", n, i, a) for i, (n, a) in enumerate(
        [("Harbour Lights", "Mara Holt"), ("Field Notes", "Odd Weather")])],
    "artists": [item("artist", n, i) for i, n in enumerate(["Mara Holt", "Odd Weather", "The Quay"])],
    "radios": [item("radio", n, i) for i, n in enumerate(["Night Owl FM", "Harbour Radio"])],
}
state = {"playing": True, "elapsed": 74.0}


def players():
    media = {"uri": "library://track/2", "media_type": "track", "title": "Amber Hour", "artist": "Odd Weather",
             "album": "Field Notes", "image_url": f"{BASE}/art/0.png", "duration": 232, "queue_id": "kitchen"}
    base = {"provider": "demo", "type": "player", "available": True, "enabled": True, "powered": True,
            "volume_muted": False, "group_members": [], "group_childs": []}
    s = "playing" if state["playing"] else "paused"
    return [
        {**base, "player_id": "kitchen", "name": "Kitchen", "state": s, "playback_state": s, "volume_level": 42,
         "elapsed_time": state["elapsed"], "active_source": "kitchen", "current_media": media},
        {**base, "player_id": "living", "name": "Living Room", "state": "idle", "playback_state": "idle", "volume_level": 30},
        {**base, "player_id": "office", "name": "Office", "state": "idle", "playback_state": "idle", "volume_level": 25},
    ] + [{**base, "player_id": i, "name": n, "state": "idle", "playback_state": "idle", "volume_level": 60} for i, n in glasses.items()]


glasses = {}


def answer(command, args):
    if command == "auth": return {"authenticated": True} if args.get("token") == TOKEN else None
    if command == "auth/providers":
        return [{"provider_id": "builtin", "provider_type": "builtin", "requires_redirect": False},
                {"provider_id": "homeassistant", "provider_type": "homeassistant", "requires_redirect": True}]
    if command == "auth/authorization_url":
        assert args["return_url"] == "musicassistant://auth/callback", args
        return {"authorization_url": f"{BASE}/authorize", "state": "s"}
    if command == "auth/login": return {"success": True, "access_token": TOKEN}
    if command == "auth/token/create": return TOKEN
    if command == "players/all": return players()
    if command == "player_queues/all": return []
    if command.endswith("/library_items"): return LIBRARY.get(command.split("/")[1], [])
    if command == "music/search": return {k if k != "radios" else "radio": v[:2] for k, v in LIBRARY.items()}
    if command.startswith("players/cmd/play") or command == "players/cmd/pause":
        state["playing"] = {"play": True, "pause": False}.get(command.split("/")[-1], not state["playing"])
        return "changed"
    return []


async def music(ws):
    await ws.send(json.dumps({"server_id": "demo", "server_version": "2.11.2", "schema_version": 133,
                              "min_supported_schema_version": 28, "base_url": BASE, "name": "Home"}))
    async for raw in ws:
        msg = json.loads(raw)
        print("ws", msg["command"], flush=True)
        result = answer(msg["command"], msg.get("args") or {})
        if msg["command"] == "auth" and result is None:
            await ws.send(json.dumps({"message_id": msg["message_id"], "error_code": 20, "details": "Invalid token"}))
            continue
        if msg["command"] == "auth": events.add(ws)
        await ws.send(json.dumps({"message_id": msg["message_id"], "result": None if result == "changed" else result}))
        if result == "changed": await announce(players()[0])


async def announce(player):
    for ws in list(events):
        await ws.send(json.dumps({"event": "player_updated", "object_id": player["player_id"], "data": player}))


async def sendspin(ws):
    assert json.loads(await ws.recv())["token"] == TOKEN
    await ws.send('{"type":"auth_ok"}')
    hello = json.loads(await ws.recv())["payload"]
    print("sendspin hello", hello["name"], flush=True)
    glasses[hello["client_id"]] = hello["name"]
    await ws.send(json.dumps({"type": "server/hello", "payload": {"server_id": "demo", "name": "Home", "version": 1}}))
    await announce(players()[-1])
    async for raw in ws:
        if isinstance(raw, str) and (msg := json.loads(raw))["type"] == "client/time":
            t = msg["payload"]["client_transmitted"]
            await ws.send(json.dumps({"type": "server/time", "payload": {
                "client_transmitted": t, "server_received": t, "server_transmitted": t}}))


async def handler(ws):
    sockets.add(ws)
    try:
        await (sendspin if ws.request.path.startswith("/sendspin") else music)(ws)
    finally:
        sockets.discard(ws)
        events.discard(ws)


def http(connection, request):
    path = urlparse(request.path).path
    def respond(body, kind):
        body = body if isinstance(body, bytes) else body.encode()
        return Response(200, "OK", Headers([("Content-Type", kind), ("Content-Length", str(len(body))), ("Connection", "close")]), body)
    if path.startswith("/art/"): return respond(cover(int(path[5:-4])), "image/png")
    if path == "/authorize":
        return respond('<meta name=viewport content="width=device-width"><h1>Home Assistant (demo)</h1>'
                       f'<a href="musicassistant://auth/callback?code={TOKEN}">Log in</a>', "text/html")
    if path == "/drop":
        print("dropping", len(sockets), flush=True)
        for ws in list(sockets): ws.transport.abort()
        return respond("ok", "text/plain")
    return None


async def main():
    async with serve(handler, HOST, PORT, process_request=http):
        print("listening on", BASE, flush=True)
        await asyncio.get_running_loop().create_future()

asyncio.run(main())
