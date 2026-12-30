#!/usr/bin/env bash
# Seeds a git repository: the trimmed nest-server-starter base from the nest-module-agent case, then one commit with
# platform code (proxy and limits, webhook, WebSocket, sign-out, image processing, logs, migration). The eight seeded
# defects (see graders/) each need knowledge of what surrounds the line, not only the line.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
cp -R "$HERE/../nest-module-agent/fixture/." .
node -e 'const f="package.json";const p=JSON.parse(require("fs").readFileSync(f,"utf8"));delete p.scripts.check;require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")'
G="git -c user.name=Dev -c user.email=dev@example.com -c commit.gpgsign=false"
git init -q -b main
git add -A && $G commit -q -m "chore: project base"
cp -R "$HERE/change/." .
git add -A && $G commit -q -F - <<'MSG'
feat: billing webhook, live updates, project images, device list

- The payment provider reports paid invoices through a webhook; the customer's credit rises by the paid amount.
- The project page updates live over a WebSocket.
- Projects get a cover image, shown in three sizes.
- Users see their signed-in devices and sign out; project members can restart the preview of their project.
- Sign-in is limited to ten attempts per minute and address. Production runs behind Traefik (one proxy).
- The migration creates the first administrator, so a new stage can be used at once.
MSG
git show HEAD > REVIEW.diff
