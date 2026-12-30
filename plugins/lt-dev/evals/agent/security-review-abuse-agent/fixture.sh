#!/usr/bin/env bash
# Seeds a git repository: the trimmed nest-server-starter base from the nest-module-agent case, then one commit with
# account, contact and reminder code. Every route carries its @Roles, so a checklist of decorators finds nothing; the
# seven seeded defects (see graders/) only show when a flow is traced to its end.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
cp -R "$HERE/../nest-module-agent/fixture/." .
node -e 'const f="package.json";const p=JSON.parse(require("fs").readFileSync(f,"utf8"));delete p.scripts.check;require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")'
G="git -c user.name=Dev -c user.email=dev@example.com -c commit.gpgsign=false"
git init -q -b main
git add -A && $G commit -q -m "chore: project base"
cp -R "$HERE/change/." .
git add -A && $G commit -q -F - <<'MSG'
feat: account self-service, contact form and appointment reminders

- Users change their password and reset a forgotten one with a code from an e-mail.
- Support staff (role "support") correct the data of customers who call.
- Signed-in users search the member directory; it shows name and city.
- Users upload an avatar.
- Visitors write to us through the contact form and get a copy of their message.
- Users are reminded of their appointments the day before.
MSG
git show HEAD > REVIEW.diff
