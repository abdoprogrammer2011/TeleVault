import type { FastifyRequest } from "fastify";

export function skipEmptyJsonBodyParsing(request: FastifyRequest): void {
  if ((request.method === "POST" || request.method === "PUT" || request.method === "PATCH") &&
      request.headers["content-type"]?.toLowerCase().startsWith("application/json") &&
      request.headers["content-length"] === "0" &&
      !request.headers["transfer-encoding"]) {
    delete request.headers["content-type"];
  }
}
