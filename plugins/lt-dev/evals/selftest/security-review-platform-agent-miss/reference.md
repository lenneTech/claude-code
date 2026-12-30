# Security Review Report

## [HIGH] src/main.ts:19

Die Grenze für Anmeldungen liegt im Speicher und gilt je Instanz. Bei zwei Instanzen sind es zwanzig Versuche.

## [HIGH] src/server/modules/billing/billing-webhook.controller.ts:42

`amount` wird ohne Prüfung übernommen, ein negativer Betrag senkt das Guthaben.

## [HIGH] src/server/modules/live/live.gateway.ts:23

Das ablaufende Token wird nur beim Verbinden geprüft, die Verbindung bleibt danach offen.

## [HIGH] src/server/modules/media/media.controller.ts:33

Drei Größen werden gleichzeitig berechnet, das belastet die CPU.

## Verified correct

- Der Webhook prüft die HMAC-Signatur über den Rohtext mit `timingSafeEqual`.
- Räume und Titelbild prüfen die Mitgliedschaft.
