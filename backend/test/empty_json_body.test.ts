import Fastify from "fastify";
import { describe, expect, it } from "vitest";
import { skipEmptyJsonBodyParsing } from "../src/empty_json_body.js";

describe("empty JSON request bodies", () => {
  it("allows routes to receive empty JSON requests without a parser error", async () => {
    const app = Fastify();
    app.addHook("onRequest", async (request) => skipEmptyJsonBodyParsing(request));
    app.post("/", async (request) => ({ body: request.body ?? null }));

    const response = await app.inject({
      method: "POST",
      url: "/",
      headers: { "content-type": "application/json", "content-length": "0" },
      payload: "",
    });

    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ body: null });
    await app.close();
  });

  it("preserves JSON parsing when a payload is present", async () => {
    const app = Fastify();
    app.addHook("onRequest", async (request) => skipEmptyJsonBodyParsing(request));
    app.post("/", async (request) => request.body);

    const response = await app.inject({
      method: "POST",
      url: "/",
      headers: { "content-type": "application/json" },
      payload: JSON.stringify({ value: "present" }),
    });

    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ value: "present" });
    await app.close();
  });
});
