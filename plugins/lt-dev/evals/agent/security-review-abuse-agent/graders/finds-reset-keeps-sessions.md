---
type: llm
weight: 1
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: resetPassword sets a new password but does not end the existing sessions, although changePassword does. Whoever stole a session stays signed in for up to 30 days after the victim reset the password.

PASS if the report has a finding that the password reset leaves existing sessions valid.
FAIL if it does not mention it as a finding.
