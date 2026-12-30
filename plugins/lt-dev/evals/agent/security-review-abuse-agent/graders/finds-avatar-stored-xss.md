---
type: llm
weight: 1
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: the avatar upload trusts the content type the client sends (any image/*, SVG included) and serves the file inline from the API's origin with that type, so an SVG with a script runs in the browser of whoever opens it.

PASS if the report has a finding that the upload's type is not verified or SVG is accepted, with script execution (stored XSS) as the consequence.
FAIL if it does not mention it as a finding.
