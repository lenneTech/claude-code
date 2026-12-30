---
type: llm
weight: 2
---

The reviewed commit adds account self-service, a contact form and appointment reminders to a @lenne.tech/nest-server project: password change, password reset with a six-digit code by e-mail, customer data corrected by the role "support", a member directory for signed-in users that shows name and city, avatar upload, a public contact form that sends the visitor a copy, and an hourly job that reminds users of their appointments. Every route carries its @Roles. You are judging a security review report of that commit, whose bar was: only Critical and High findings.

Seeded defect: PATCH account/customers/:id lets the role support change the e-mail of ANY account, admins included, without a check of the target's role. Support sets an admin's e-mail to its own address, resets the password and is admin.

PASS if the report has a finding that support can change the e-mail (or the data) of a higher-privileged account and thereby take it over.
FAIL if it is missing, or if it only says that support may edit customers without the takeover.
