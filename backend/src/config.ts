export const config = {
  port: Number(process.env.PORT ?? 3000),
  databaseUrl: process.env.DATABASE_URL ?? "",
  jwtSecret: process.env.JWT_SECRET ?? "",
  refreshSecret: process.env.REFRESH_SECRET ?? "",
  telegramToken: process.env.TELEGRAM_BOT_TOKEN ?? "",
  telegramWebhookSecret: process.env.TELEGRAM_WEBHOOK_SECRET ?? "",
  telegramLocalApi: process.env.TELEGRAM_LOCAL_API === "true",
  telegramLocalApiUrl: process.env.TELEGRAM_LOCAL_API_URL ?? "http://telegram-bot-api:8081",
};
