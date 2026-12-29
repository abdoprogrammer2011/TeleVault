export interface TelegramLinkRecord {
  state: "pending" | "linked" | "revoked";
  chat_id: string | number | null;
  linked_at: Date | string | null;
  revoked_at: Date | string | null;
}

export interface TelegramLinkCodeRecord {
  expires_at: Date | string;
  consumed_at: Date | string | null;
  created_at: Date | string;
  is_active: boolean;
}

export function resolveTelegramLinkStatus(
  link: TelegramLinkRecord | undefined,
  code: TelegramLinkCodeRecord | undefined,
) {
  const activeCode = code?.is_active === true && !code.consumed_at;
  const state = link?.state === "linked"
    ? "linked"
    : activeCode
      ? "pending"
      : link?.state === "revoked"
        ? "revoked"
        : code
          ? "expired"
          : link?.state === "pending"
            ? "pending"
            : "unlinked";
  const timestamps = [
    link?.linked_at,
    link?.revoked_at,
    code?.created_at,
    code?.consumed_at,
  ].filter((value): value is Date | string => value != null);
  const latestTimestamp = timestamps.sort(
    (left, right) => timestampMillis(right) - timestampMillis(left),
  )[0] ?? null;

  return {
    state,
    chat_id: state === "linked" ? link?.chat_id ?? null : null,
    linked_at: link?.linked_at ?? null,
    revoked_at: link?.revoked_at ?? null,
    code_expires_at: state === "pending" ? code?.expires_at ?? null : null,
    last_updated_at: latestTimestamp,
  };
}

function timestampMillis(value: Date | string): number {
  return value instanceof Date ? value.getTime() : Date.parse(value);
}
