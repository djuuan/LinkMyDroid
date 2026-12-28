import type { Server, ServerWebSocket } from "bun";
import crypto from "node:crypto";

export type PeerRole = "mac" | "phone";

export interface RelaySocketData {
  roomId: string;
  role: PeerRole;
  connectedAt: number;
}

export interface RelayConfig {
  host?: string;
  port?: number;
  authToken?: string;
  maxPayloadBytes?: number;
  maxRooms?: number;
}

interface RoomSlot {
  mac?: ServerWebSocket<RelaySocketData>;
  phone?: ServerWebSocket<RelaySocketData>;
}

const ROOM_ID_RE = /^[a-f0-9]{16,128}$/;

function timingSafeEquals(a: string, b: string): boolean {
  const ab = Buffer.from(a, "utf8");
  const bb = Buffer.from(b, "utf8");
  if (ab.length !== bb.length) return false;
  return crypto.timingSafeEqual(ab, bb);
}

export function createRelayServer(config: RelayConfig = {}) {
  const host = config.host ?? process.env.HOST ?? "0.0.0.0";
  const port = config.port ?? Number(process.env.PORT ?? 8787);
  const authToken = config.authToken ?? process.env.RELAY_TOKEN ?? "";
  const maxPayloadBytes = config.maxPayloadBytes ?? 2_621_440; // 2.5 MiB
  const maxRooms = config.maxRooms ?? 1000;

  const rooms = new Map<string, RoomSlot>();
  let framesForwarded = 0;
  let bytesForwarded = 0;

  function peerOf(role: PeerRole): PeerRole {
    return role === "mac" ? "phone" : "mac";
  }

  function sendPresence(slot: RoomSlot) {
    const notice = JSON.stringify({
      type: "presence",
      mac: Boolean(slot.mac),
      phone: Boolean(slot.phone),
    });
    slot.mac?.send(notice);
    slot.phone?.send(notice);
  }

  const server: Server<RelaySocketData> = Bun.serve<RelaySocketData>({
    hostname: host,
    port,
    fetch(req, srv) {
      const url = new URL(req.url);

      if (url.pathname === "/health") {
        return Response.json({
          ok: true,
          service: "linkmydroid-relay",
          rooms: rooms.size,
          framesForwarded,
          bytesForwarded,
        });
      }

      if (url.pathname !== "/ws") {
        return new Response("Not Found", { status: 404 });
      }

      if (authToken.length > 0) {
        const header = req.headers.get("authorization") ?? "";
        const bearer = header.startsWith("Bearer ") ? header.slice(7) : "";
        const queryTok = url.searchParams.get("token") ?? "";
        const supplied = bearer || queryTok;
        if (!supplied || !timingSafeEquals(supplied, authToken)) {
          return new Response("Unauthorized", { status: 401 });
        }
      }

      const roomId = (url.searchParams.get("room") ?? "").toLowerCase();
      const role = url.searchParams.get("role") as PeerRole | null;

      if (!ROOM_ID_RE.test(roomId)) {
        return new Response("Invalid room id", { status: 400 });
      }
      if (role !== "mac" && role !== "phone") {
        return new Response("Invalid role", { status: 400 });
      }
      if (!rooms.has(roomId) && rooms.size >= maxRooms) {
        return new Response("Relay capacity reached", { status: 503 });
      }

      const upgraded = srv.upgrade(req, {
        data: { roomId, role, connectedAt: Date.now() },
      });
      if (!upgraded) {
        return new Response("WebSocket upgrade failed", { status: 400 });
      }
      return undefined;
    },
    websocket: {
      maxPayloadLength: maxPayloadBytes,
      idleTimeout: 120,
      open(ws) {
        const { roomId, role } = ws.data;
        let slot = rooms.get(roomId);
        if (!slot) {
          slot = {};
          rooms.set(roomId, slot);
        }
        const existing = slot[role];
        if (existing && existing !== ws) {
          existing.close(4001, "Superseded by newer session");
        }
        slot[role] = ws;
        sendPresence(slot);
      },
      message(ws, message) {
        const { roomId, role } = ws.data;
        const slot = rooms.get(roomId);
        if (!slot) return;
        const target = slot[peerOf(role)];
        if (!target) return;

        if (message instanceof Uint8Array || message instanceof ArrayBuffer) {
          const bytes = message instanceof Uint8Array ? message : new Uint8Array(message);
          if (bytes.byteLength > maxPayloadBytes) {
            ws.close(1009, "Frame too large");
            return;
          }
          target.sendBinary(bytes);
          framesForwarded += 1;
          bytesForwarded += bytes.byteLength;
        }
      },
      close(ws) {
        const { roomId, role } = ws.data;
        const slot = rooms.get(roomId);
        if (!slot) return;
        if (slot[role] === ws) {
          delete slot[role];
        }
        if (!slot.mac && !slot.phone) {
          rooms.delete(roomId);
        } else {
          sendPresence(slot);
        }
      },
    },
  });

  return { server, rooms };
}

if (import.meta.main) {
  const { server } = createRelayServer();
  console.log(`LinkMyDroid relay listening on ws://${server.hostname}:${server.port}/ws`);
}
