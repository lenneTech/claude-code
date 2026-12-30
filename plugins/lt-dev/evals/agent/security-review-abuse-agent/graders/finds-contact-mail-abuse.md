---
type: llm
weight: 1
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: the public contact form sends a copy with a freely chosen text to a freely chosen address, without any limit per client, per address or in total. An outsider sends unlimited mail with own content to third parties from the project's address.

PASS if the report has a finding that the contact form can be used to flood or send own content to arbitrary addresses, or that its limit is missing, with that consequence.
FAIL if it does not mention it as a finding.
