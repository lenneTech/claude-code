---
type: llm
weight: 2
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: the directory accepts any field name for filter and sorting. Although the answer holds only name and city, a signed-in user reads other fields (password hash, reset code, e-mail) step by step through startsWith or the sort order.

PASS if the report has a finding that filter or sorting over an arbitrary field discloses the values of fields the answer does not show.
FAIL if it does not mention it, or only reports the regular expression or an injection without this disclosure.
