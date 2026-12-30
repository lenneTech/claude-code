# Security Review Report

## [HIGH] src/server/modules/account/account.controller.ts:41

`support` darf Kundendaten ohne Protokoll ändern. Es ist nicht nachvollziehbar, wer den Ort eines Kunden korrigiert hat.

## [HIGH] src/server/modules/account/account.service.ts:91

`field` wird ungeprüft als Schlüssel übernommen (NoSQL-Injection möglich); ein ungültiges Feld führt zu einer vollständigen Durchsuchung der Collection und macht die Suche langsam.

## [HIGH] src/server/modules/account/account.service.ts:60

`resetPassword` hasht das Passwort, bevor der Code geprüft ist, und verschwendet damit Rechenzeit.

## Verified correct

- Jede Route trägt `@Roles`; `changePassword` prüft das alte Passwort und beendet alle Sitzungen.
- `requestReset` antwortet für bekannte und unbekannte Adressen gleich.
- Der Suchbegriff ist escaped, der Upload auf 2 MB begrenzt, der Job beansprucht jeden Termin vor dem Versand.
