const http = require("http");

const files = new Map();
let messageId = 1000;
let failFirstDocument = true;

const server = http.createServer(async (req, res) => {
  res.setHeader("content-type", "application/json");
  if (req.method === "POST" && req.url === "/sendDocument") {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    if (failFirstDocument) {
      failFirstDocument = false;
      res.statusCode = 503;
      res.end(JSON.stringify({ ok: false, description: "transient mock delivery failure" }));
      return;
    }
    const documentMarker = Buffer.from('name="document"');
    const markerIndex = body.indexOf(documentMarker);
    let payload = body;
    if (markerIndex >= 0) {
      const headerEnd = body.indexOf(Buffer.from("\r\n\r\n"), markerIndex);
      if (headerEnd >= 0) {
        payload = body.subarray(headerEnd + 4);
        const boundaryIndex = payload.indexOf(Buffer.from("\r\n--"));
        if (boundaryIndex >= 0) payload = payload.subarray(0, boundaryIndex);
      }
    }
    const fileId = `mock-${++messageId}`;
    files.set(fileId, payload);
    res.end(JSON.stringify({ ok: true, result: { message_id: messageId, document: { file_id: fileId } } }));
    return;
  }
  if (req.method === "POST" && req.url === "/getFile") {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const request = JSON.parse(Buffer.concat(chunks).toString() || "{}");
    res.end(JSON.stringify({ ok: true, result: { file_path: request.file_id } }));
    return;
  }
  if (req.method === "GET" && req.url.startsWith("/file/")) {
    const fileId = decodeURIComponent(req.url.slice(req.url.lastIndexOf("/") + 1));
    if (!files.has(fileId)) {
      res.statusCode = 404;
      res.end(JSON.stringify({ ok: false, description: "file not found" }));
      return;
    }
    res.setHeader("content-type", "application/octet-stream");
    res.write(files.get(fileId));
    res.end();
    return;
  }
  res.statusCode = 404;
  res.end(JSON.stringify({ ok: false, description: "not found" }));
});

server.listen(8080, "0.0.0.0");
