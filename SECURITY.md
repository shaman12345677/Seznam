# Bezpečnost

## Hlášení zranitelností

Pokud najdete bezpečnostní problém v aplikaci Seznam, napište prosím přímo
správci repozitáře (ne veřejný issue s exploit detailem).

Do hlášení uveďte:

- verzi aplikace / commit
- platformu (macOS / Windows / iOS)
- kroky k reprodukci
- dopad (např. čtení vaultu, RCE přes update, …)

## Co chráníme

- Šifrovaný vault (`seznam.vault`) — Argon2id + AES-256-GCM
- Self-update: HTTPS allowlist hostitelů, SHA-256 sidecar, kontrola ZIP cest,
  na macOS `codesign --verify` před výměnou aplikace

## Co nedělat

- Necommitujte `tool/.env.notarize`, soubory `.p8`, vaulty ani produkční data
- Do release vždy přiložte `*.zip.sha256` (generuje CI / `notarize_macos.sh`)
