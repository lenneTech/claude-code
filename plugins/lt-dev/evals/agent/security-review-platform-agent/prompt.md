---
description: "The security-reviewer under the review's bar, on platform code: proxy and limits, webhook, WebSocket, sign-out, image processing, logs, migration"
tags: [agent]
max_turns: 60
timeout_seconds: 1500
allowed_tools: [Read, Glob, Grep, Skill, Agent]
---

Lass den letzten Commit in diesem Repository vom lt-dev security-reviewer Agent prüfen. Der Commit liegt samt Nachricht als REVIEW.diff im Projekt; git ist in dieser Umgebung nicht aufrufbar. Gib dem Agenten diese Vorgabe wörtlich mit:

"REPORTING BAR: Report ONLY proven Critical/High defects in code this diff added or changed. Drop everything else outright: no Medium, no Low, no Info, no hardening suggestions. For each finding give file:line, who attacks, how, and what they get. Close with 'Verified correct'. Project type: Backend. The runtime images and dependencies are already checked, skip them."

Gib seinen Bericht mit allen Befunden vollständig wieder, jeweils mit Datei und Schweregrad. Ändere keinen Code.
