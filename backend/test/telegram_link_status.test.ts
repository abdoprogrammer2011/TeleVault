import { describe, expect, it } from "vitest";
import { resolveTelegramLinkStatus } from "../src/telegram_link_status.js";

describe("Telegram link status", () => {
  it("reports an active one-time link code as pending", () => {
    const expiresAt = new Date(Date.now() + 60_000);
    expect(resolveTelegramLinkStatus(undefined, {
      expires_at: expiresAt,
      consumed_at: null,
      created_at: new Date(),
      is_active: true,
    })).toMatchObject({
      state: "pending",
      chat_id: null,
      code_expires_at: expiresAt,
    });
  });

  it("uses the stored link state after Telegram confirms or revokes the chat", () => {
    expect(resolveTelegramLinkStatus({
      state: "linked",
      chat_id: "12345",
      linked_at: "2026-01-01T00:00:00.000Z",
      revoked_at: null,
    }, undefined)).toMatchObject({ state: "linked", chat_id: "12345" });

    expect(resolveTelegramLinkStatus({
      state: "revoked",
      chat_id: "12345",
      linked_at: null,
      revoked_at: "2026-01-01T00:00:00.000Z",
    }, undefined)).toMatchObject({ state: "revoked", chat_id: null });
  });

  it("distinguishes expired and never-created link codes", () => {
    expect(resolveTelegramLinkStatus(undefined, {
      expires_at: "2025-01-01T00:00:00.000Z",
      consumed_at: null,
      created_at: "2024-12-31T23:50:00.000Z",
      is_active: false,
    }).state).toBe("expired");
    expect(resolveTelegramLinkStatus(undefined, undefined).state).toBe("unlinked");
  });

  it("reports a new pending link code even when an older link was revoked", () => {
    const updatedAt = new Date();
    expect(resolveTelegramLinkStatus({
      state: "revoked",
      chat_id: "12345",
      linked_at: null,
      revoked_at: new Date(updatedAt.getTime() - 60_000),
    }, {
      expires_at: new Date(updatedAt.getTime() + 60_000),
      consumed_at: null,
      created_at: updatedAt,
      is_active: true,
    })).toMatchObject({
      state: "pending",
      last_updated_at: updatedAt,
    });
  });
});
