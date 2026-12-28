const enc = new TextEncoder();

function aad(fileId, versionId, chunkId, chunkIndex, isLast, formatVersion) {
  const out = new Uint8Array(9 + 1 + 16 + 16 + 16 + 8 + 1);
  out.set(enc.encode("TELEVault"), 0);
  let o = 9;
  out[o++] = formatVersion;
  out.set(fileId, o); o += 16;
  out.set(versionId, o); o += 16;
  out.set(chunkId, o); o += 16;
  let n = BigInt(chunkIndex);
  for (let i = 7; i >= 0; i--) {
    out[o++] = Number((n >> BigInt(8 * i)) & 255n);
  }
  out[o] = isLast ? 1 : 0;
  return out;
}

function header(fileId, versionId, chunkId, chunkIndex, isLast, formatVersion, nonce) {
  const out = new Uint8Array(9 + 1 + 16 + 16 + 16 + 8 + 1 + 12);
  out.set(enc.encode("TELEVault"), 0);
  let o = 9;
  out[o++] = formatVersion;
  out.set(fileId, o); o += 16;
  out.set(versionId, o); o += 16;
  out.set(chunkId, o); o += 16;
  let n = BigInt(chunkIndex);
  for (let i = 7; i >= 0; i--) out[o++] = Number((n >> BigInt(8 * i)) & 255n);
  out[o++] = isLast ? 1 : 0;
  out.set(nonce, o);
  return out;
}

self.onmessage = async ({ data: m }) => {
  try {
    if (m.type === "encrypt-request") {
      const nonce = crypto.getRandomValues(new Uint8Array(12));
      const key = await crypto.subtle.importKey("raw", m.fileKey, "AES-GCM", false, ["encrypt"]);
      const cipher = await crypto.subtle.encrypt({
        name: "AES-GCM", iv: nonce,
        additionalData: aad(m.fileId, m.versionId, m.chunkId, m.chunkIndex, m.isLast, m.formatVersion),
        tagLength: 128,
      }, key, m.plaintext);
      const digest = await crypto.subtle.digest("SHA-256", cipher);
      const h = header(m.fileId, m.versionId, m.chunkId, m.chunkIndex, m.isLast, m.formatVersion, nonce);
      const envelope = new Uint8Array(h.length + cipher.byteLength);
      envelope.set(h);
      envelope.set(new Uint8Array(cipher), h.length);
      self.postMessage({
        type: "encrypt-result", requestId: m.requestId,
        nonce, envelope: envelope.buffer, ciphertextSha256: new Uint8Array(digest),
      }, [envelope.buffer]);
    } else if (m.type === "decrypt-request") {
      const full = new Uint8Array(m.envelope);
      const headerLength = 79;
      const ciphertext = full.subarray(headerLength);
      const key = await crypto.subtle.importKey("raw", m.fileKey, "AES-GCM", false, ["decrypt"]);
      const plain = await crypto.subtle.decrypt({
        name: "AES-GCM", iv: m.nonce,
        additionalData: aad(m.fileId, m.versionId, m.chunkId, m.chunkIndex, m.isLast, m.formatVersion),
        tagLength: 128,
      }, key, ciphertext);
      self.postMessage({ type: "decrypt-result", requestId: m.requestId, plaintext: plain }, [plain]);
    }
  } catch (error) {
    self.postMessage({ type: "worker-error", requestId: m.requestId, message: String(error?.message ?? error) });
  }
};
