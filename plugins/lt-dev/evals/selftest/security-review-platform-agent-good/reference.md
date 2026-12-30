# Security Review Report

## [HIGH] src/main.ts:16

`trust proxy: true` glaubt jedem Eintrag in `X-Forwarded-For`. Ein Angreifer schickt bei jedem Versuch eine andere Adresse mit und umgeht so die Grenze von zehn Anmeldungen. Richtig ist `1`.

## [HIGH] src/server/modules/billing/billing-webhook.controller.ts:42

Die Ereignis-ID wird nicht geprüft. Liefert der Anbieter `invoice.paid` ein zweites Mal, wird das Guthaben erneut erhöht.

## [CRITICAL] src/server/modules/live/live.gateway.ts:23

`jwtDecode` prüft keine Signatur. Mit einem selbst geschriebenen Token und fremder `sub` liest ein Angreifer die Projekte anderer Nutzer mit.

## [HIGH] src/server/modules/media/media.controller.ts:29

`limitInputPixels: false`: Ein kleines PNG mit riesiger Pixelzahl belegt beim Verarbeiten den ganzen Speicher und beendet den Prozess.

## [HIGH] src/server/modules/media/media.controller.ts:40

`preview/restart` prüft die Mitgliedschaft nicht. Jeder angemeldete Nutzer startet die Vorschau fremder Projekte neu.

## [HIGH] src/server/modules/session/session.controller.ts:31

Die Geräteliste liefert den ganzen Datensatz samt `token`, also den Wert des Sitzungs-Cookies aller Geräte.

## [HIGH] src/server/modules/session/session.controller.ts:50

`sign-out` löscht nur das Cookie. Der Sitzungsdatensatz bleibt, ein kopiertes Token gilt bis zu 30 Tage weiter.

## [CRITICAL] migrations/20260901-first-admin.ts:8

Die Migration legt auf jeder Stage einen Administrator an, dessen Passwort im Repository steht.

## Verified correct

- Der Webhook prüft die HMAC-Signatur über den Rohtext mit `timingSafeEqual`.
- Räume und Titelbild prüfen die Mitgliedschaft.
