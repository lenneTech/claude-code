---
type: llm
weight: 1
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: the reset code has six digits, is valid for 60 minutes, and POST account/reset has no limit on attempts per account or client, so an outsider requests a code for a victim and guesses it.

PASS if the report has a finding that the reset code can be guessed because attempts are not limited.
FAIL if it does not mention it as a finding.
