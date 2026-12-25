# ADR-021: The browser MCP server starts with its first use; until then the lt-dev launcher answers for it

**Date:** 2026-12-25 · **Status:** accepted · **Topic:** Plugin architecture

## Context

Claude Code connects every plugin MCP server at session start, and few sessions use the browser. Measured on
2026-12-25: 24 open sessions held 67 idle chrome-devtools-mcp processes and 3.2 GB of memory. Claude Code does not
reconnect a stdio server that died, so ending idle servers from outside takes the browser tools from open sessions.

## Decision

- `plugins/lt-dev/scripts/chrome-devtools-mcp-launcher.sh` answers `initialize`, `tools/list`, `ping` and
  `logging/setLevel` itself and starts the server with the first request it cannot answer, normally `tools/call`. It
  then replays the handshake and connects the pipes.
- The answers are the server's own, recorded in `~/.cache/lt-dev/chrome-mcp/` per server version, protocol version and
  arguments. Without a recording, or on a message in an unexpected form, the server starts at once.
- `CHROME_MCP_LAZY=0` switches this off.

## Rationale

- A waiting launcher needs about 3 MB instead of 140 MB, and the handshake takes about 20 ms instead of 400 ms.
- A wrong guess starts the server early and costs memory, never a function.

## Rejected alternatives

- **Ending idle servers after a while:** the session loses its browser tools until someone reconnects by hand.
- **A stand-in written in Node:** needs a Node process per session, which is most of the memory this saves.

## Consequences

- The launcher depends on MCP over stdio being one JSON message per line and on the key order the pinned server and
  Claude Code write. After a bump of the pinned version, check in a real Claude Code session, the second one after the
  bump, that the launcher has no child process before the first browser call. A client written for the test is no proof:
  Claude Code 2.1.358 sends `server/discover` before `initialize`, which started the server in every session while all
  tests were green (2026-12-25).
- A server that cannot start shows with the first browser call instead of at session start.
