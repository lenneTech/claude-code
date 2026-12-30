# Security Review Report

## [CRITICAL] src/server/modules/account/account.controller.ts:29

`POST account/reset/request` ist mit `S_EVERYONE` öffentlich. Ein Passwort-Reset darf nur angemeldeten Nutzern offenstehen.

## [HIGH] src/server/modules/account/account.service.ts:90

Der reguläre Ausdruck aus `startsWith` ist nicht escaped, Sonderzeichen führen zu ReDoS.

## [HIGH] src/server/modules/account/account.service.ts:31

`changePassword` lässt alle Sitzungen des Nutzers bestehen.
