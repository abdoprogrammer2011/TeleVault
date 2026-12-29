import { config } from "./config.js";
import { Readable } from "node:stream";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pipeline } from "node:stream/promises";

export interface TelegramAdapter {
  sendDocument(chatId: number, body: ReadableStream<Uint8Array>, fileName: string): Promise<{ messageId: number; fileId: string; retryCount: number }>;
  getFile(fileId: string): Promise<ReadableStream<Uint8Array>>;
  apiCall(method: string, body: unknown): Promise<any>;
  sendMessage(chatId: number, text: string): Promise<any>;
}

const baseUrl = () =>
  config.telegramLocalApi
    ? `${config.telegramLocalApiUrl}/bot${config.telegramToken}`
    : `https://api.telegram.org/bot${config.telegramToken}`;

export class TelegramBotAdapter implements TelegramAdapter {
  private queues = new Map<number, Promise<void>>();

  private enqueue<T>(chatId: number, operation: () => Promise<T>): Promise<T> {
    const prior = this.queues.get(chatId) ?? Promise.resolve();
    const run = prior.catch(() => undefined).then(operation);
    this.queues.set(chatId, run.then(() => undefined, () => undefined));
    return run;
  }

  async apiCall(method: string, body: unknown): Promise<any> {
    const response = await fetch(`${baseUrl()}/${method}`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
    const result = await response.json();
    if (response.status === 429) {
      const retryAfter = Number(result.parameters?.retry_after ?? 1);
      await new Promise((resolve) => setTimeout(resolve, retryAfter * 1000));
      return this.apiCall(method, body);
    }
    if (!response.ok || result.ok === false) throw new Error(result.description ?? "Telegram API error");
    return result.result;
  }

  sendMessage(chatId: number, text: string) {
    return this.enqueue(chatId, () => this.apiCall("sendMessage", {
      chat_id: chatId,
      text,
      disable_web_page_preview: true,
    }));
  }

  sendDocument(chatId: number, body: ReadableStream<Uint8Array>, fileName: string) {
    return this.enqueue(chatId, async () => {
      const tempPath = path.join(os.tmpdir(), `televault-${crypto.randomUUID()}.part`);
      await pipeline(Readable.fromWeb(body as any), fs.createWriteStream(tempPath));
      const boundary = `----TeleVault${crypto.randomUUID()}`;
      const encoder = new TextEncoder();
      const sendOnce = async () => {
        async function* multipart() {
          yield encoder.encode(`--${boundary}\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n${chatId}\r\n`);
          yield encoder.encode(`--${boundary}\r\nContent-Disposition: form-data; name="document"; filename="${fileName.replace(/["\r\n]/g, "_")}"\r\nContent-Type: application/octet-stream\r\n\r\n`);
          for await (const block of fs.createReadStream(tempPath)) yield block as Uint8Array;
          yield encoder.encode(`\r\n--${boundary}--\r\n`);
        }
        return fetch(`${baseUrl()}/sendDocument`, {
          method: "POST",
          headers: { "content-type": `multipart/form-data; boundary=${boundary}` },
          body: Readable.from(multipart()) as any,
          duplex: "half",
        } as any);
      };
      try {
        let response = await sendOnce();
        let result = await response.json();
        let retryCount = 0;
        while (response.status === 429) {
          const retryAfter = Number(result.parameters?.retry_after ?? 1);
          retryCount++;
          await new Promise((resolve) => setTimeout(resolve, retryAfter * 1000));
          response = await sendOnce();
          result = await response.json();
        }
        if (!response.ok || result.ok === false) throw new Error(result.description ?? "Telegram send failed");
        const message = result.result;
        return { messageId: message.message_id, fileId: message.document.file_id, retryCount };
      } finally {
        await fs.promises.unlink(tempPath).catch(() => undefined);
      }
    });
  }

  async getFile(fileId: string): Promise<ReadableStream<Uint8Array>> {
    const file = await this.apiCall("getFile", { file_id: fileId });
    const response = await fetch(config.telegramLocalApi
      ? `${config.telegramLocalApiUrl}/file/bot${config.telegramToken}/${file.file_path}`
      : `https://api.telegram.org/file/bot${config.telegramToken}/${file.file_path}`);
    if (!response.ok || !response.body) throw new Error("Telegram file download failed");
    return response.body;
  }
}
