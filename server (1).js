// Tiny relay server for "Our World". Rooms are private by code, max 6 people.
const http = require("http");
const { WebSocketServer } = require("ws");

const PORT = process.env.PORT || 8080;
const MAX_PER_ROOM = 6;
const COLORS = ["#e84a5f", "#2a9df4", "#f9c80e", "#43aa8b", "#b565d9", "#ff8c42"];

const server = http.createServer((req, res) => {
  res.writeHead(200, { "Content-Type": "text/plain" });
  res.end("Our World relay is running");
});

const wss = new WebSocketServer({ server });
const rooms = new Map(); // room -> Set<ws>
let nextId = 1;

const MAX_OUTFIT = 20;
const clampOutfit = (v) => Math.max(0, Math.min(MAX_OUTFIT, parseInt(v) || 0));

function findPeer(room, id) {
  const set = rooms.get(room);
  if (!set) return null;
  return [...set].find((c) => c.id === Number(id)) || null;
}

function send(ws, obj) {
  if (ws.readyState === 1) ws.send(JSON.stringify(obj));
}

function broadcast(room, obj, except) {
  const set = rooms.get(room);
  if (!set) return;
  for (const c of set) if (c !== except) send(c, obj);
}

function leave(ws) {
  if (!ws.room) return;
  const set = rooms.get(ws.room);
  if (set) {
    set.delete(ws);
    broadcast(ws.room, { t: "leave", id: ws.id }, ws);
    if (set.size === 0) rooms.delete(ws.room);
  }
  ws.room = null;
}

wss.on("connection", (ws) => {
  ws.isAlive = true;
  ws.room = null;
  ws.on("pong", () => (ws.isAlive = true));

  ws.on("message", (raw) => {
    let m;
    try {
      m = JSON.parse(raw.toString());
    } catch {
      return;
    }

    if (m.t === "join" && !ws.room) {
      const room = String(m.room || "").slice(0, 30);
      const name = String(m.name || "Guest").slice(0, 20);
      if (!room) return;
      let set = rooms.get(room);
      if (!set) {
        set = new Set();
        rooms.set(room, set);
      }
      if (set.size >= MAX_PER_ROOM) {
        send(ws, { t: "error", msg: "Room is full" });
        ws.close();
        return;
      }
      const used = new Set([...set].map((c) => c.color));
      const color = COLORS.find((c) => !used.has(c)) || COLORS[0];
      ws.id = nextId++;
      ws.gender = m.gender === "f" ? "f" : "m";
      ws.outfit = clampOutfit(m.outfit);
      ws.name = name;
      ws.color = color;
      ws.room = room;
      const players = [...set].map((c) => ({ id: c.id, name: c.name, color: c.color, gender: c.gender, outfit: c.outfit }));
      send(ws, { t: "welcome", id: ws.id, color, players });
      broadcast(room, { t: "join", id: ws.id, name, color, gender: ws.gender, outfit: ws.outfit }, ws);
      set.add(ws);
      return;
    }

    if (!ws.room) return;

    if (m.t === "state") {
      broadcast(ws.room, { t: "state", id: ws.id, p: m.p, r: m.r, e: m.e }, ws);
    } else if (m.t === "outfit") {
      ws.outfit = clampOutfit(m.o);
      broadcast(ws.room, { t: "outfit", id: ws.id, o: ws.outfit }, ws);
    } else if (m.t === "dress_req") {
      const target = findPeer(ws.room, m.to);
      if (target && target !== ws) send(target, { t: "dress_req", from: ws.id, o: clampOutfit(m.o) });
    } else if (m.t === "dress_reply") {
      const target = findPeer(ws.room, m.to);
      if (target) send(target, { t: "dress_reply", from: ws.id, ok: !!m.ok });
    } else if (m.t === "chat") {
      const text = String(m.text || "").slice(0, 300);
      if (text) broadcast(ws.room, { t: "chat", id: ws.id, name: ws.name, text }, null);
    }
  });

  ws.on("close", () => leave(ws));
  ws.on("error", () => leave(ws));
});

setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) {
      ws.terminate();
      continue;
    }
    ws.isAlive = false;
    ws.ping();
  }
}, 30000);

server.listen(PORT, () => console.log("Relay listening on " + PORT));
