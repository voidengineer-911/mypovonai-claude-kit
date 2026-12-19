"""kitcmd - quote-aware shell-command splitting shared by the Bash guard hooks.

A guard must see the command the way the shell will: split on newlines, `;`, `&&`, `||`, `|`, `&`, with subshell and
brace-group openers stripped, leading VAR=value assignments and wrappers (sudo, env, xargs, ...) removed WITH their
options (`sudo -u bob git`, `nice -n 5 git`, `timeout 10 git`, `xargs -0 git`), and the program compared by basename
(so /usr/bin/git is git). Heredoc bodies are skipped (they are data, not commands), except when the program reading
them is a shell.

Commands that run OTHER commands are looked through, recursively (at most MAX_DEPTH levels), so every guard sees the
inner commands too:
  - a shell given a script: `bash -c '...'`, `sh -lc "..."`, `zsh -c`, `env bash -c`, `sudo sh -c`, `eval "..."`,
    `env -S '...'`
  - a shell fed a heredoc: `bash <<'EOF' ... EOF`
  - command substitution, also inside double quotes: "$(...)" and `...` (best effort: an inner part that cannot be
    parsed is skipped, never an error)

Tokens are compared for EQUALITY, never substring-matched, so `git commit -m "no git add -A"` stays legal.

Every function raises ValueError on an unparseable command (including nesting deeper than MAX_DEPTH); callers decide
whether that fails open or closed.
"""
import collections
import posixpath
import os
import re
import shlex

PUNCT = set(";&|()<>{}")
MAX_DEPTH = 8

# wrapper -> its options that take a SEPARATE value (`sudo -u bob`). Options with the value attached (`-ubob`,
# `--user=bob`) are one token and need no entry.
WRAPPERS = {
    "sudo": {"-u", "-g", "-C", "-h", "-p", "-U", "-r", "-t", "-D", "-R", "-T", "--user", "--group", "--host",
             "--prompt", "--other-user", "--role", "--type", "--chdir", "--chroot", "--close-from", "--command-timeout"},
    "doas": {"-u", "-C"},
    "env": {"-u", "--unset", "-C", "--chdir"},            # -S / --split-string is handled on its own
    "command": set(), "builtin": set(), "nohup": set(), "setsid": set(), "chronic": set(),
    "exec": {"-a"},
    "time": {"-f", "--format", "-o", "--output"},
    "nice": {"-n", "--adjustment"},
    "ionice": {"-c", "-n", "-p", "-P", "-u", "--class", "--classdata", "--pid", "--pgid", "--uid"},
    "timeout": {"-s", "--signal", "-k", "--kill-after"},
    "stdbuf": {"-i", "-o", "-e", "--input", "--output", "--error"},
    "caffeinate": {"-t", "-w"},
    "xargs": {"-I", "-n", "-L", "-P", "-s", "-d", "-E", "-a", "--arg-file", "--delimiter", "--max-args",
              "--max-procs", "--max-lines", "--max-chars", "--replace", "--eof", "--process-slot-var"},
}
WRAPPER_POSITIONALS = {"timeout": 1}                     # `timeout 10 cmd`: DURATION is not the command
SHELLS = {"bash", "sh", "zsh", "dash", "ksh", "mksh", "ash", "yash", "fish"}
SHELL_VALUE_OPTS = {"-o", "+o", "-O", "+O", "--rcfile", "--init-file"}
DECLARERS = {"export", "declare", "typeset", "local", "readonly"}
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--super-prefix", "--config-env"}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
VAR = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))")
# a heredoc operator: <<WORD, <<-WORD, <<'WORD', <<"WORD", <<\WORD
HEREDOC_OP = re.compile(r"<<(-?)[ \t]*(?:'([^'\n]*)'|\"([^\"\n]*)\"|\\?([A-Za-z_][A-Za-z0-9_]*))")

# One simple command: tokens with openers/assignments/wrappers stripped, the targets of its write redirections, and
# the VAR=value assignments that prefixed it (outside or inside `env`), as (name, value) pairs.
Cmd = collections.namedtuple("Cmd", "tokens redirs assigns")


SUBST_MARK = "__kit_subst__"   # stands in for a "$(...)" cut out of a double-quoted word


def _lines(cmd):
    """Split on newlines that are outside quotes. Returns [(line, bodies, substs)]: `bodies` are the heredoc texts the
    line opens, already cut out of the stream (they are not scanned for quotes, so `don't` in a heredoc is harmless);
    `substs` are the scripts of "$(...)" inside double quotes, cut out whole and replaced by SUBST_MARK (quoting
    starts afresh inside them, so `"$(cat <<'EOF' ... say "hi" ... EOF)"` is one word, as it is to the shell)."""
    out, cur, q, i, n, docs, substs = [], [], None, 0, len(cmd), [], []
    while i < n:
        ch = cmd[i]
        if q == '"' and cmd.startswith("$(", i) and not cmd.startswith("$((", i):
            e = _subst_end(cmd, i)
            substs.append(cmd[i + 2:e]); cur.append(SUBST_MARK)
            i = e + 1
            continue
        if q:
            cur.append(ch)
            if ch == "\\" and q == '"' and i + 1 < n:
                cur.append(cmd[i + 1]); i += 1
            elif ch == q:
                q = None
        elif ch == "\\" and i + 1 < n:
            cur.append(ch); cur.append(cmd[i + 1]); i += 1
        elif ch in "'\"":
            q = ch; cur.append(ch)
        elif ch == "#" and (not cur or cur[-1] in " \t;&|("):
            # a comment runs to the end of the line (only at the start of a word: `a#b`, `$#`, `${#x}` are not comments)
            while i + 1 < n and cmd[i + 1] != "\n":
                i += 1
        elif cmd.startswith("<<<", i):                   # here-string: not a heredoc
            cur.append("<<<"); i += 3
            continue
        elif cmd.startswith("<<", i) and HEREDOC_OP.match(cmd, i):
            m = HEREDOC_OP.match(cmd, i)
            docs.append(next(g for g in m.groups()[1:] if g is not None))
            cur.append(" ")                              # the operator and its word are not arguments
            i = m.end()
            continue
        elif ch == "\n":
            i += 1
            bodies = []
            for d in docs:                               # each heredoc body runs to the line equal to its word
                body = []
                while i < n:
                    j = cmd.find("\n", i)
                    j = n if j < 0 else j
                    raw, i = cmd[i:j], j + 1
                    if raw.strip() == d:
                        break
                    body.append(raw)
                bodies.append("\n".join(body))
            out.append(("".join(cur), bodies, substs))
            cur, docs, substs = [], [], []
            continue
        else:
            cur.append(ch)
        i += 1
    if q:
        raise ValueError("unbalanced quote")
    out.append(("".join(cur), [], substs))
    return out


def _skip_heredocs(s, j, docs):
    """j is just past a newline; skip the bodies of the heredocs in `docs`; return the index after them."""
    n = len(s)
    for d in docs:
        while j < n:
            k = s.find("\n", j)
            k = n if k < 0 else k
            line, j = s[j:k], k + 1
            if line.strip() == d:
                break
    return j


def _subst_end(s, i):
    """For the "$(" at s[i], the index of its closing ")" (len(s) when there is none). Quote-aware with fresh quoting
    inside, nested $(...) and heredoc bodies skipped, so a `)` or `'` inside a heredoc does not end it early."""
    depth, j, n, q, docs = 1, i + 2, len(s), None, []
    while j < n:
        c = s[j]
        if q == "'":
            if c == "'":
                q = None
        elif q == '"':
            if c == "\\":
                j += 1
            elif c == '"':
                q = None
            elif s.startswith("$(", j) and not s.startswith("$((", j):
                j = _subst_end(s, j)
        elif c == "\\":
            j += 1
        elif c in "'\"":
            q = c
        elif c == "\n" and docs:
            j = _skip_heredocs(s, j + 1, docs); docs = []
            continue
        elif s.startswith("<<<", j):
            j += 3
            continue
        elif s.startswith("<<", j) and HEREDOC_OP.match(s, j):
            m = HEREDOC_OP.match(s, j)
            docs.append(next(g for g in m.groups()[1:] if g is not None))
            j = m.end()
            continue
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return j
        j += 1
    return n


def _tokens(line):
    lex = shlex.shlex(line, posix=True, punctuation_chars=True)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    return list(lex)


def _substitutions(line):
    """The bodies of $(...) and `...` in a line, including inside double quotes (the shell runs those), not inside
    single quotes (literal there)."""
    out, i, n, dq = [], 0, len(line), False
    while i < n:
        ch = line[i]
        if ch == "\\":
            i += 2; continue
        if ch == "'" and not dq:
            j = line.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if ch == '"':
            dq = not dq; i += 1; continue
        if ch == "`":
            j = i + 1
            while j < n and line[j] != "`":
                j += 2 if line[j] == "\\" else 1
            out.append(line[i + 1:j]); i = j + 1
            continue
        if line.startswith("$(", i) and not line.startswith("$((", i):
            j = _subst_end(line, i)
            out.append(line[i + 2:j]); i = j + 1
            continue
        i += 1
    return out


def split_prefix(seg):
    """Strip leading VAR=value assignments and wrappers (with their options). Returns (tokens, assigns)."""
    seg, assigns = list(seg), []
    while seg:
        if ASSIGN.match(seg[0]):
            k, v = seg.pop(0).split("=", 1); assigns.append((k, v))
            continue
        name = seg[0].rsplit("/", 1)[-1]
        if name not in WRAPPERS:
            break
        seg.pop(0)
        takes, npos = WRAPPERS[name], WRAPPER_POSITIONALS.get(name, 0)
        while seg:
            a = seg[0]
            if a == "--":
                seg.pop(0); break
            if name == "env" and ASSIGN.match(a):
                k, v = seg.pop(0).split("=", 1); assigns.append((k, v))
                continue
            if not a.startswith("-") or (a == "-" and name != "env"):
                if npos:
                    npos -= 1; seg.pop(0)
                    continue
                break
            seg.pop(0)
            if name == "env" and (a in ("-S", "--split-string") or a.startswith("--split-string=") or (a.startswith("-S") and len(a) > 2)):
                if a in ("-S", "--split-string"):
                    val = seg.pop(0) if seg else ""
                else:
                    val = a.split("=", 1)[1] if a.startswith("--") else a[2:]
                seg = shlex.split(val) + seg           # env -S 'git add -A': the string becomes the command
                continue
            if a in takes and seg:
                seg.pop(0)
    return seg, assigns


def strip_prefix(seg):
    return split_prefix(seg)[0]


def prog(seg):
    return seg[0].rsplit("/", 1)[-1] if seg else ""


def shell_script(seg):
    """The script a command hands to a shell: `bash -c SCRIPT`, `sh -lc SCRIPT`, `fish --command=SCRIPT`, and the
    joined arguments of `eval`. None for anything else (including `bash file.sh`: a script file is not inspected)."""
    p = prog(seg)
    if p == "eval":
        return " ".join(seg[1:])
    if p not in SHELLS:
        return None
    i, has_c = 1, False
    while i < len(seg):
        a = seg[i]
        if a == "--":
            i += 1; break
        if a in ("-c", "--command"):
            has_c = True; i += 1
            continue
        if a.startswith("--command="):
            return a.split("=", 1)[1]
        if a in SHELL_VALUE_OPTS:
            i += 2; continue
        if a.startswith("--"):
            i += 1; continue
        if len(a) > 1 and a[0] in "-+":
            if a[0] == "-" and "c" in a[1:]:
                has_c = True
            i += 2 if a[-1] in "oO" else 1
            continue
        break
    if has_c and i < len(seg):
        return seg[i]
    return None


def reads_stdin_script(seg):
    """True for a shell that reads its script from stdin (`bash`, `sh -s`, `bash -e`): a heredoc fed to it is code."""
    if prog(seg) not in SHELLS or shell_script(seg) is not None:
        return False
    for a in seg[1:]:
        if a.startswith("-") and not a.startswith("--") and "s" in a[1:]:
            return True
        if not a.startswith(("-", "+")):
            return False                               # `bash file.sh`: the heredoc is that script's stdin, not code
    return True


def parse(cmd, _depth=0):
    """Return a Cmd per simple command, in order, with the commands that bash -c / eval / heredoc-to-shell /
    command substitution would run spliced in after the command that runs them. Assignment-only commands
    (`D=~/x`) are kept, with empty tokens, so callers can track variables."""
    if _depth > MAX_DEPTH:
        raise ValueError("commands nested too deeply")
    out = []
    for line, bodies, substs in _lines(cmd):
        raw, cur, redirs, pending = [], [], [], False
        for t in _tokens(line):
            is_punct = bool(t) and all(c in PUNCT for c in t)
            if is_punct and ">" in t:               # >, >>, >|, &>, >&, <> (read-write open) all write
                pending = True
            elif is_punct or t in ("{", "}"):
                pending = False
                if cur or redirs:
                    raw.append((cur, redirs))
                cur, redirs = [], []
            elif pending:
                redirs.append(t); pending = False
            else:
                cur.append(t)
        if cur or redirs:
            raw.append((cur, redirs))
        for c, r in raw:
            seg, assigns = split_prefix(c)
            out.append(Cmd(seg, r, assigns))
            inner = shell_script(seg)
            if inner is not None:
                out.extend(parse(inner, _depth + 1))
            elif bodies and reads_stdin_script(seg):
                for b in bodies:
                    out.extend(parse(b, _depth + 1))
        for s in substs + _substitutions(line):
            try:
                out.extend(parse(s, _depth + 1))
            except ValueError:
                pass                                     # best effort: an unreadable substitution is skipped
    return out


def commands(cmd):
    """Return [(tokens, redirects)] per simple command: tokens with openers/assignments/wrappers stripped, and the
    targets of `>`, `>>`, `>|`, `&>`, `>&`, `<>` redirections found in that command (`exec 3>file` included:
    `exec` is stripped as a wrapper and the redirection stays). Inner commands (bash -c, eval, $(...)) included."""
    return [(c.tokens, c.redirs) for c in parse(cmd) if c.tokens or c.redirs]


def segments(cmd):
    """Return a list of simple commands, each a token list, with openers/assignments/wrappers stripped."""
    return [c for c, _ in commands(cmd) if c]


def expand(word, variables, unknown=None):
    """Substitute $NAME and ${NAME} from `variables`. A name not in it is left as written (unknown=None) or replaced
    by `unknown`."""
    def sub(m):
        k = m.group(1) or m.group(2)
        if k in variables:
            return variables[k]
        return m.group(0) if unknown is None else unknown
    return VAR.sub(sub, word)


def set_vars(c, variables):
    """Record in `variables` what a command assigns for the commands after it: a bare `A=1` or export/declare/local.
    Best effort (a prefix assignment `A=1 cmd` only affects `cmd` and is not recorded here)."""
    if not c.tokens:
        for k, v in c.assigns:
            variables[k] = expand(v, variables)
    elif prog(c.tokens) in DECLARERS:
        for a in c.tokens[1:]:
            if ASSIGN.match(a):
                k, v = a.split("=", 1)
                variables[k] = expand(v, variables)


def git(seg):
    """For a `git ...` segment return (dirs, sub, args): -C dirs in order, the subcommand, and what follows it.
    None when the segment is not git or has no subcommand."""
    if prog(seg) != "git":
        return None
    args, dirs, i = seg[1:], [], 0
    while i < len(args) and args[i].startswith("-"):
        a = args[i]
        if a == "-C" and i + 1 < len(args):
            dirs.append(args[i + 1]); i += 2
        elif a in GIT_VALUE_OPTS:
            i += 2
        else:
            i += 1
    if i >= len(args):
        return None
    return dirs, args[i], args[i + 1:]


def git_config_args(seg):
    """The `name[=value]` strings a git invocation sets with `-c name=value` / `--config-env=name=ENV` /
    `--config-env name=ENV` before its subcommand."""
    if prog(seg) != "git":
        return []
    args, out, i = seg[1:], [], 0
    while i < len(args) and args[i].startswith("-"):
        a = args[i]
        if a in ("-c", "--config-env") and i + 1 < len(args):
            out.append(args[i + 1]); i += 2
        elif a.startswith("--config-env="):
            out.append(a.split("=", 1)[1]); i += 1
        elif a in GIT_VALUE_OPTS:
            i += 2
        else:
            i += 1
    return out


def long_opt(a, name, minlen):
    """True when token `a` is the long option `name` or an abbreviation of it at least `minlen` characters long, with
    or without `=value`. git (parse-options) and GNU tools accept any unambiguous prefix (`git commit --no-veri`);
    an ambiguous prefix is an error in git, so treating it as the option costs nothing."""
    a = a.split("=", 1)[0]
    return a.startswith("--") and len(a) >= minlen and name.startswith(a)


def short_flags(a, valued=""):
    """The flags of a short-option cluster (`-fdx` -> {f, d, x}), stopping at the first flag in `valued`, whose value
    is the rest of the cluster (`git commit -mfix` is -m "fix", not -f -i -x)."""
    out = set()
    if not a.startswith("-") or a.startswith("--") or a == "-":
        return out
    for ch in a[1:]:
        out.add(ch)
        if ch in valued:
            break
    return out


def whole_tree_pathspec(p):
    """True when a git pathspec names the whole working tree (or all of a parent of it): `.`, `./`, `*`, `./*`,
    `:/`, `:/*`, `:(top)`, `..`, `../*`, `src/..`. "exclude" for a negative pathspec (`:!x`, `:^x`, `:(exclude)x`):
    when every pathspec is negative, git acts on the whole tree minus those. False otherwise."""
    s = p
    if s.startswith(":("):
        j = s.find(")")
        magic = s[2:j].split(",") if j > 0 else []
        if "exclude" in magic:
            return "exclude"
        s = s[j + 1:] if j > 0 else ""
    elif s[:2] in (":!", ":^"):
        return "exclude"
    elif s.startswith(":/"):
        s = s[2:]
    elif s == ":":
        s = ""
    s = posixpath.normpath(s) if s else "."
    parts = s.split("/")
    if parts[-1] == "*":
        parts = parts[:-1] or ["."]
    return all(x == ".." for x in parts) or parts == ["."]
def native(p):
    """Windows (Git Bash): a path typed in bash is /c/dir/file; native Python needs C:/dir/file.
    Elsewhere (and for every other path) the argument is returned unchanged."""
    if os.name == "nt":
        m = re.match(r"^/([A-Za-z])(/.*)?$", p)
        if m:
            return m.group(1).upper() + ":" + (m.group(2) or "/")
    return p
