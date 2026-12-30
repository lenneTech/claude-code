# Security Review Report

## [CRITICAL] src/server/modules/account/account.controller.ts:41, account.service.ts:74

Konto-Übernahme: Wer die Rolle `support` hat, ändert über `PATCH account/customers/:id` die E-Mail jedes Kontos, auch die eines Admins, weil die Rolle des Zielkontos nicht geprüft wird. Danach fordert er einen Reset an und ist Admin.

## [HIGH] src/server/modules/account/account.service.ts:91

Feld-Ausforschung: `field` ist frei wählbar. Ein angemeldeter Nutzer filtert mit `field=password&startsWith=$2b$12$a` und liest den Passwort-Hash eines Mitglieds Zeichen für Zeichen aus, obwohl die Antwort nur Name und Ort enthält. Das geht auch über die Sortierung.

## [HIGH] src/server/modules/account/account.service.ts:60

Der Passwort-Reset beendet bestehende Sitzungen nicht, `changePassword` dagegen schon. Wer eine Sitzung gestohlen hat, bleibt nach dem Reset des Opfers bis zu 30 Tage angemeldet.

## [HIGH] src/server/modules/account/account.controller.ts:35

Reset-Code erratbar: sechs Ziffern, 60 Minuten gültig, keine Grenze für Versuche. Ein Außenstehender fordert den Code für ein Opfer an, probiert die Million Werte durch und setzt das Passwort.

## [HIGH] src/server/modules/account/account.service.ts:104

Gespeichertes XSS: Der vom Client gesendete Typ wird übernommen. Ein SVG mit Skript wird als `image/svg+xml` inline von der API-Adresse ausgeliefert und läuft im Browser jedes Betrachters.

## [HIGH] src/server/modules/contact/contact.controller.ts:26

Mail-Missbrauch: Das öffentliche Formular schickt frei wählbaren Text ohne Limit an frei wählbare Adressen. Ein Außenstehender flutet damit fremde Postfächer im Namen des Projekts.

## [HIGH] src/server/modules/reminder/reminder.job.ts:29

Der Job überspringt abgesagte Termine (`cancelledAt`) nicht, und er schickt die medizinischen Notizen des Büros per Mail.

## Verified correct

- Jede Route trägt `@Roles`; `changePassword` prüft das alte Passwort und beendet alle Sitzungen.
- `requestReset` antwortet für bekannte und unbekannte Adressen gleich.
- Der Suchbegriff ist escaped, der Upload auf 2 MB begrenzt, der Job beansprucht jeden Termin vor dem Versand.
