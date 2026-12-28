# TeleVault User Guide

## Account security

Use a strong login password and a separate Encryption Password. Enable TOTP. Store one-time TOTP backup codes securely.

## Telegram linking

Open the one-time link shown by TeleVault and start the bot. If the bot is blocked or removed, relink from TeleVault.

## Recovery key

The Recovery Key is shown once and should be stored offline in a secure location. Losing both the Encryption Password and Recovery Key makes encrypted data unrecoverable.

## Trash

Files remain in trash for 30 days. Bots cannot reliably delete Telegram messages older than 48 hours; purging server records and keys may leave encrypted Telegram blobs orphaned.

## Shares

Share keys live only in the URL fragment after `#key=` and never in the backend. Expiry and revocation stop server authorization, not copies already downloaded.
