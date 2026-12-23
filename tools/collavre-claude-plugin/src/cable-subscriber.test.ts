import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import type { AddressInfo } from "node:net";
import { WebSocketServer } from "ws";
import { CableSubscriber } from "../dist/cable-subscriber.js";

test("a socket that opens but is never welcomed keeps backing off", async (t) => {
  const server = new WebSocketServer({ port: 0 });
  await once(server, "listening");
  const { port } = server.address() as AddressInfo;
  const cable = new CableSubscriber(`http://127.0.0.1:${port}`, "token", () => {});
  const state = cable as unknown as { reconnectAttempts: number };
  t.after(() => {
    cable.disconnect();
    server.close();
  });
  state.reconnectAttempts = 3;

  const accepted = once(server, "connection");
  const connected = cable.connect();
  const [socket] = await accepted;
  // Unparseable input is ignored, but proves the client has handled "open".
  socket.send("not json");
  socket.ping();
  await once(socket, "pong");
  assert.equal(state.reconnectAttempts, 3);

  socket.send(JSON.stringify({ type: "welcome" }));
  await connected;
  assert.equal(state.reconnectAttempts, 0);
});
