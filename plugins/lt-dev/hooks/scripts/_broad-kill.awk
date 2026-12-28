# Finds commands that end processes by a pattern broad enough to hit foreign ones. Used by
# block-dangerous-bash.sh: reads the shell command on stdin, prints a reason or nothing.
#
# It reads the command the way a shell does (quotes, substitutions, heredocs, pipelines), so
# text that only mentions a kill (a commit message, echo, grep, a file written from a heredoc)
# is not mistaken for one. POSIX awk apart from split(s, a, "").
#
# Inside a word an expansion is kept as \001NAME\002, a command substitution as \001(\002.

{ n = split($0, line, ""); for (k = 1; k <= n; k++) if (line[k] != "\r") C[++END_] = line[k]; C[++END_] = "\n" }

END {
  g = "node nodejs node_modules npm npx pnpm yarn bun deno claude python java ruby perl php docker dockerd com.docker docker-desktop"
  g = g " containerd orbstack colima chrome chromium google electron firefox safari bash zsh dash fish shell ssh sshd tmux screen"
  g = g " mongo mongod mongosh redis redis-server postgres postgresql mysql mysqld nginx caddy cursor code git launchd systemd"
  n = split(g, line, " ")
  for (k = 1; k <= n; k++) GENERIC[strip(line[k])] = 1
  GENERIC["google chrome"] = GENERIC["docker desktop"] = GENERIC["google chrome helper"] = 1
  USERNAME = strip(ENVIRON["USER"] != "" ? ENVIRON["USER"] : ENVIRON["LOGNAME"])
  GENERAL = "the pattern names a general program that other sessions and apps run too"
  UNFILTERED = "the list holds every process of the user or the machine"
  POS = 1; LIMIT = END_
  parse("")
}

function found(reason) { print reason; exit }

# ── What counts as broad ──

function strip(p) {
  p = tolower(p)
  gsub(/[][\\^$.*+?(){}]/, "", p)
  gsub(/^[ \t]+|[ \t]+$/, "", p)
  return p
}

function broad(p, exact,    parts, n, i, q, had) {
  if (p ~ /^\([^()]*\)$/) p = substr(p, 2, length(p) - 2)
  n = (p ~ /\(/ || p == "") ? 0 : split(p, parts, "|")
  if (n == 0) { n = 1; parts[1] = p }
  for (i = 1; i <= n; i++) {
    q = parts[i]
    had = gsub(/\001[^\002]*\002/, "", q)
    q = strip(q)
    if (q == "" && had) return "the pattern is only a variable, which can match almost every process"
    if (q == "") return "the pattern is empty and matches every process"
    sub(/\/+$/, "", q)
    if (!had && (q == USERNAME || q ~ /^\/(users|home)(\/[^\/]*)?$/ \
      || q ~ /^\/(applications|bin|etc|library|opt|private|system|tmp|usr|var|volumes)$/))
      return "the pattern is a user name or top-level path that nearly every process carries"
    if (!exact && length(q) < 4) return "the pattern is too short"
    if (q ~ /^\/.*\//) sub(/^.*\//, "", q)
    if (q in GENERIC) return GENERAL
    sub(/[0-9]+$/, "", q)
    if (q in GENERIC) return GENERAL
  }
  return ""
}

# Reason why the process selection of pkill, pgrep or killall is broad, "" when it is narrow.
function selection(cmd, w, i, n,    o, c, k, takes, long, narrow, exact, full, val, r) {
  takes = cmd == "killall" ? "utcsoyn" : "FGMNPUcdgjrstuO"
  long = "^--(signal|parent|pgroup|group|session|terminal|euid|uid|pidfile|delimiter|older|runstates|ns|nslist|cgroup|user|younger-than|older-than)$"
  exact = cmd == "killall"
  for (; i <= n && w[i] ~ /^-./; i++) {
    o = w[i]
    if (o == "--") { i++; val = 1; break }
    if (o ~ /^--(help|version|list)$/ || (o ~ /^-[hVl]$/ && n == i) || o == "-0") return ""
    if (o ~ /^--/) {
      if (o ~ /^--(inverse)$/) return "an inverted match hits every other process"
      if (o ~ /^--(parent|pidfile|pgroup|session|terminal)/) narrow = 1
      if (o ~ long) i++
      continue
    }
    if (o ~ /^-([0-9]+|[A-Z][A-Z][A-Z0-9]+)$/) continue
    for (k = 2; k <= length(o); k++) {
      c = substr(o, k, 1)
      if (c == "v" && cmd != "killall") return "an inverted match hits every other process"
      if (c == "x") exact = 1
      if (c == "f") full = 1
      if ((c == "m" || c == "r") && cmd == "killall") exact = 0
      if (index(takes, c)) {
        r = k < length(o) ? substr(o, k + 1) : w[++i]
        if (cmd != "killall" && index("FPgst", c) && !(c == "P" && r ~ /^[01]?$/)) narrow = 1
        break
      }
    }
  }
  if (!val)
    for (k = i; k <= n; k++)
      if (w[k] ~ /^-./) return "options after the pattern are read as further patterns on macOS and BSD"
  if (narrow) return ""
  if (i > n) return "without a pattern it hits every process of the user"
  for (; i <= n; i++) if ((r = broad(w[i], exact && !full)) != "") return r
  return ""
}

# Whether ps w[i..n] lists every process: a selection such as -e, aux or -u <user>, and none
# that names single processes, groups or terminals.
function everyprocess(w, i, n,    o, c, k, all) {
  for (; i <= n; i++) {
    o = w[i]
    if (o ~ /^--(pid|ppid|sid|tty|group|Group)/) return 0
    if (o ~ /^--/) continue
    for (k = o ~ /^-/ ? 2 : 1; k <= length(o); k++) {
      c = substr(o, k, 1)
      if (c ~ /[pgGstCq0-9]/) return 0
      if (c ~ /[aAexU]/ || c == "u" && o ~ /^-/) all = 1
      if (c ~ /[oOU]/ || c == "u" && o ~ /^-u/) { if (k == length(o)) i++; break }
    }
  }
  return all
}

# A filter for p on a process list: a narrow pattern clears the reason, a broad one sets it
# only as the first filter.
function filter(p,    s) {
  s = broad(p, 0)
  if (s == "" || ALLPS) PR = s
  ALLPS = 0
}

# The same for an awk program: its /patterns/ filter unless negated, any other condition counts
# as narrow, and a program that only prints leaves the list as it is.
function awkfilter(p,    q, neg, hit) {
  while (match(p, /!?[ \t]*\/([^\/\\]|\\.)+\//)) {
    q = substr(p, RSTART, RLENGTH)
    neg = q ~ /^!/ || substr(p, 1, RSTART - 1) ~ /!~?[ \t]*$/
    p = substr(p, 1, RSTART - 1) " " substr(p, RSTART + RLENGTH)
    if (neg) continue
    sub(/^[ \t]*\//, "", q); sub(/\/$/, "", q)
    filter(q); hit = 1
  }
  gsub(/!~?|N[RF][ \t]*[<>=]+[ \t]*[0-9]+/, "", p)
  if (!hit && PR == UNFILTERED && p ~ /[<>=~]|index|match/) { PR = ""; ALLPS = 0 }
}

# ── Commands ──

function base(s) { sub(/^.*\//, "", s); return s }

# Runs one simple command w[i..n]. SUB is the reason of a substitution inside it; PS and PR carry
# the state of the pipeline (source is a process list, reason why it is broad).
function command_(w, i, n, sub_, viaxargs,    c, k, r, s, name) {
  while (i <= n) {
    if (w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) {
      name = w[i]; sub(/\+?=.*/, "", name); VAR[name] = sub_; i++; continue
    }
    c = base(w[i])
    if (c ~ /^(if|then|else|elif|do|while|until|!|\{|\}|builtin|coproc)$/) { i++; continue }
    if (c == "command" && w[i + 1] ~ /^-[vV]/) return
    if (c !~ /^(sudo|doas|command|exec|nohup|env|time|nice|timeout|gtimeout|setsid|stdbuf|xargs|caffeinate)$/) break
    if (c == "xargs") viaxargs = 1
    for (i++; i <= n && w[i] ~ /^-./; i++)
      if ((c == "sudo" || c == "doas") && w[i] ~ /^-[ugpCDhRrTt]$/ || c == "nice" && w[i] == "-n" \
        || c ~ /timeout/ && w[i] ~ /^-[sk]$/ || c == "env" && w[i] ~ /^-[uCS]$/ || c == "xargs" && w[i] ~ /^-[InPLsdEJR]$/) i++
    if (c ~ /timeout/) i++
  }
  if (i > n) return
  c = base(w[i])

  if (c == "pkill" || c == "killall") {
    if ((r = selection(c, w, i + 1, n)) != "") found(r)
  } else if (c == "pgrep") {
    PS = 1; PR = selection(c, w, i + 1, n)
  } else if (c == "ps") {
    PS = 1; PR = everyprocess(w, i + 1, n) ? UNFILTERED : ""; ALLPS = 1
  } else if (c == "echo" || c == "printf") {
    PS = 1; PR = sub_; ALLPS = 0
    for (k = i + 1; k <= n; k++)
      for (s = w[k]; match(s, /\001[^\002]*\002/); s = substr(s, RSTART + RLENGTH)) {
        name = substr(s, RSTART + 1, RLENGTH - 2)
        if (VAR[name] != "") PR = VAR[name]
      }
    if (PR == UNFILTERED) ALLPS = 1
  } else if (c ~ /^[gmn]?awk$/ && PS) {
    for (k = i + 1; k <= n && w[k] ~ /^-./; k++) if (w[k] ~ /^-[Fv]$/) k++
    if (k <= n) awkfilter(w[k])
  } else if (c ~ /^([ef]?grep|rg)$/ && PS) {
    r = 0
    for (k = i + 1; k <= n && w[k] ~ /^-./; k++) {
      if (w[k] ~ /^-[A-Za-z]*v/ || w[k] == "--invert-match") r = 1
      if (w[k] == "-e") { k++; break }
    }
    if (!r && k <= n) filter(w[k])
  } else if (c == "kill") {
    if (viaxargs && PR != "") found(PR)
    if (sub_ != "") found(sub_)
    if (!viaxargs && n == i + 1 && w[n] == "-1") found("kill -1 can signal every process of the user")
    for (k = i + 1; k <= n; k++) {
      if (k > i + 1 && w[k] == "-1") found("kill with the target -1 signals every process of the user")
      s = w[k]
      if (match(s, /\001[^\002]*\002/)) {
        name = substr(s, RSTART + 1, RLENGTH - 2)
        if (VAR[name] != "") found(VAR[name])
      }
    }
  } else if (c == "for") {
    # A loop over an unfiltered list usually picks in its body.
    VAR[w[i + 1]] = sub_ == UNFILTERED ? "" : sub_
  } else if (c == "read") {
    if (PR != "" && PR != UNFILTERED) VAR[w[n]] = PR
  } else if (c ~ /^(bash|sh|zsh|dash|ksh)$/) {
    SHELLRAN = 1
    for (k = i + 1; k <= n && w[k] ~ /^-/; k++)
      if (w[k] ~ /^-[a-z]*c$/) { nested(w[k + 1]); break }
  } else if (c == "eval" || c == "ssh") {
    k = i + 1
    if (c == "ssh") {
      SHELLRAN = 1
      for (; k <= n && w[k] ~ /^-./; k++) if (w[k] ~ /^-[BbcDEeFIiJLlmOopQRSWw]$/) k++
      k++
    }
    for (s = ""; k <= n; k++) s = s w[k] " "
    nested(s)
  } else if (c == "trap") {
    nested(w[i + 1])
  } else if (PR == UNFILTERED && c !~ /^(cat|cut|head|tail|sort|tee|tr|uniq)$/) {
    PR = ""; ALLPS = 0
  }
}

# ── Shell reading ──

# Parses a string of its own: appended to C, read there, then the old position is restored.
function nested(s, asquoted,    p, l, n, i, a) {
  # An expansion the outer shell already read goes back to its source form.
  gsub(/\001\(\002/, "$_", s)
  while (match(s, /\001[^\002]*\002/))
    s = substr(s, 1, RSTART - 1) "${" substr(s, RSTART + 1, RLENGTH - 2) "}" substr(s, RSTART + RLENGTH)
  p = POS; l = LIMIT
  n = split(s, a, "")
  POS = END_ + 1
  for (i = 1; i <= n; i++) C[++END_] = a[i]
  LIMIT = END_
  if (asquoted) quoted(""); else parse("")
  POS = p; LIMIT = l
}

# At a $ or backtick: consumes the expansion and returns its marker.
function expansion(    s, c, d) {
  if (C[POS] == "`") {
    for (POS++; POS <= LIMIT && C[POS] != "`"; POS++) { if (C[POS] == "\\") POS++; s = s C[POS] }
    POS++
    nested(s)
    return "\001(\002"
  }
  c = C[++POS]
  if (c == "(" && C[POS + 1] == "(") {
    for (d = 0; POS <= LIMIT; POS++) {
      if (C[POS] == "(") d++
      if (C[POS] == ")" && --d == 0) break
    }
    POS++
    return "\001(\002"
  }
  if (c == "(") { POS++; parse(")"); return "\001(\002" }
  if (c == "{") {
    for (POS++; POS <= LIMIT && C[POS] ~ /[A-Za-z0-9_$!@*#?]/; POS++) s = s C[POS]
    for (d = 1; POS <= LIMIT; POS++) {
      if (C[POS] == "{") d++
      if (C[POS] == "}" && --d == 0) break
    }
    POS++
    return "\001" s "\002"
  }
  if (c ~ /[A-Za-z_]/) {
    for (; POS <= LIMIT && C[POS] ~ /[A-Za-z0-9_]/; POS++) s = s C[POS]
    return "\001" s "\002"
  }
  if (c ~ /[0-9$!@*#?]/) { POS++; return "\001" c "\002" }
  return "$"
}

# Reads double-quoted text up to stop.
function quoted(stop,    s, c) {
  while (POS <= LIMIT) {
    c = C[POS]
    if (c == stop) { POS++; break }
    if (c == "\\") {
      c = C[POS + 1]; POS += 2
      if (c == "\n") continue
      s = s (c ~ /[$`"\\]/ ? "" : "\\") c
    } else if (c == "$" || c == "`") s = s expansion()
    else { s = s c; POS++ }
  }
  return s
}

# Reads commands up to stop (")" for a substitution or subshell). Leaves in SUBR the reason why
# the processes it prints are a broad selection.
function parse(stop,    w, n, word, has, skip, sub_, c, any, ps, pr, all, h, hd, hq, hx, ran, k, s, ln) {
  ps = PS; pr = PR; all = ALLPS; ran = SHELLRAN
  PS = 0; PR = ""; ALLPS = 0; SHELLRAN = 0; n = 0; h = 0
  while (POS <= LIMIT + 1) {
    c = POS > LIMIT ? "" : C[POS]
    # Blanks and operators end a word.
    if (c == "" || c ~ /[ \t\n;|&()<>]/) {
      if ((c == "<" || c == ">") && word ~ /^[0-9]+$/) { word = ""; has = 0 }
      if (has) { if (skip) skip = 0; else w[++n] = word; word = ""; has = 0 }
      if (c == " " || c == "\t") { POS++; continue }
      if (c == "<" && C[POS + 1] == "<" && C[POS + 2] != "<") {
        POS += 2
        if (!h) SHELLRAN = 0
        h++; hd[h] = ""; hq[h] = 0; hx[h] = 0
        if (C[POS] == "-") POS++
        while (C[POS] == " " || C[POS] == "\t") POS++
        for (; POS <= LIMIT && C[POS] !~ /[ \t\n;|&()<>]/; POS++)
          if (C[POS] ~ /["'\\]/) hq[h] = 1; else hd[h] = hd[h] C[POS]
        continue
      }
      if ((c == "<" || c == ">") && C[POS + 1] == "(") { POS += 2; parse(")"); word = "\001(\002"; has = 1; continue }
      if (c == "<" || c == ">" || c == "&" && C[POS + 1] == ">") {
        for (POS++; POS <= LIMIT && C[POS] ~ /[<>&|]/; POS++);
        skip = 1
        continue
      }
      # Everything left ends the command.
      if (n) command_(w, 1, n, sub_, 0)
      if (PR != "" && (c != "|" || C[POS + 1] == "|")) any = PR
      if (n && h && SHELLRAN) for (k = 1; k <= h; k++) hx[k] = 1
      if (c != "|" || C[POS + 1] == "|") if (n || c != "\n") { PS = 0; PR = ""; ALLPS = 0 }
      n = 0; sub_ = ""; skip = 0
      POS++
      if (c == "" || c == ")" && stop == ")") break
      if (c == "(") { parse(")"); if (SUBR != "") any = SUBR }
      if (c == "\n" && h) {
        for (k = 1; k <= h; k++) {
          s = ""
          while (POS <= LIMIT) {
            for (ln = ""; POS <= LIMIT && C[POS] != "\n"; POS++) ln = ln C[POS]
            POS++
            word = ln; sub(/^\t+/, "", word)
            if (word == hd[k]) break
            if (hx[k] || !hq[k]) s = s ln "\n"
          }
          if (hx[k]) nested(s); else if (!hq[k]) nested(s, 1)
        }
        h = 0; word = ""
      }
      continue
    }
    if (c == "#" && !has) { while (POS <= LIMIT && C[POS] != "\n") POS++; continue }
    has = 1
    if (c == "\\") {
      if (C[POS + 1] == "\n") { if (word == "") has = 0 } else word = word C[POS + 1]
      POS += 2
    } else if (c == "'") {
      for (POS++; POS <= LIMIT && C[POS] != "'"; POS++) word = word C[POS]
      POS++
    } else if (c == "\"" || c == "$" || c == "`") {
      SUBR = ""
      if (c == "\"") { POS++; word = word quoted("\"") } else word = word expansion()
      if (SUBR != "") sub_ = SUBR
      SUBR = ""
    } else { word = word c; POS++ }
  }
  PS = ps; PR = pr; ALLPS = all; SHELLRAN = ran
  SUBR = any
}
