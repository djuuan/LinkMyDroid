import { describe, expect, test } from "bun:test";
import { createRelayServer } from "./index";

const VALID_ROOM = "840f4796853c585050e0038f1c06307fc814d0cba2b687623ec470bf88159ed7";

function openWs(url: string, headers?: Record<string, string>): Promise<WebSocket> {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url, headers ? { headers } as never : undefined);
    ws.binaryType = "arraybuffer";
    ws.addEventListener("open", () => resolve(ws), { once: true });
    ws.addEventListener("error", (e) => reject(e), { once: true });
  });
}

describe("LinkMyDroid zero-knowledge relay", () => {
  test("health endpoint and token authentication", async () => {
    const { server } = createRelayServer({ port: 0, authToken: "secret-token-123" });
    try {
      const base = `http://127.0.0.1:${server.port}`;
      const health = await fetch(`${base}/health`).then((r) => r.json());
      expect(health.ok).toBe(true);
      expect(health.service).toBe("linkmydroid-relay");

      const unauth = await fetch(`${base}/ws?room=${VALID_ROOM}&role=mac`);
      expect(unauth.status).toBe(401);

      const badRoom = await fetch(`${base}/ws?room=short&role=mac&token=secret-token-123`);
      expect(badRoom.status).toBe(400);
    } finally {
      server.stop(true);
    }
  });

  test("forwards opaque binary LMD1 frames between mac and phone in same room", async () => {
    const { server } = createRelayServer({ port: 0, authToken: "tok" });
    try {
      const wsBase = `ws://127.0.0.1:${server.port}/ws`;
      const mac = await openWs(`${wsBase}?room=${VALID_ROOM}&role=mac&token=tok`);
      const phone = await openWs(`${wsBase}?room=${VALID_ROOM}&role=phone&token=tok`);

      const received = new Promise<Uint8Array>((resolve) => {
        phone.addEventListener("message", (ev) => {
          if (ev.data instanceof ArrayBuffer) {
            resolve(new Uint8Array(ev.data));
          }
        });
      });

      const sample = new Uint8Array([0x4c, 0x4d, 0x44, 0x31, 0x01, 0x10, 0xde, 0xad, 0xbe, 0xef]);
      mac.send(sample);

      const got = await received;
      expect(Array.from(got)).toEqual(Array.from(sample));

      mac.close();
      phone.close();
    } finally {
      server.stop(true);
    }
  });
});
