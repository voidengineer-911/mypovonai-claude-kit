"""kitcmd - quote-aware shell-command splitting shared by the Bash guard hooks.

A guard must see the command the way the shell will: split on newlines, `;`, `&&`, `||`, `|`, `&`, with subshell and
brace-group openers stripped, leading VAR=value assignments and wrappers (sudo, env, ...) removed, and the program
compared by basename (so /usr/bin/git is git). Heredoc bodies are skipped (they are data, not commands).
Tokens are compared for EQUALITY, never substring-matched, so `git commit -m "no git add -A"` stays legal.

Every function raises ValueError on an unparseable command; callers fail OPEN on it.
"""
import os
import re
import shlex

PUNCT = set(";&|()<>{}")
WRAPPERS = {"sudo", "env", "command", "nohup", "time", "exec", "builtin", "nice", "caffeinate"}
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--super-prefix", "--config-env"}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
HEREDOC = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")


def _lines(cmd):
    """Split on newlines that are outside quotes; drop heredoc bodies."""
    out, cur, q, i = [], [], None, 0
    while i < len(cmd):
        ch = cmd[i]
        if q:
            cur.append(ch)
            if ch == "\\" and q == '"' and i + 1 < len(cmd):
                cur.append(cmd[i + 1]); i += 1
            elif ch == q:
                q = None
        elif ch == "\\" and i + 1 < len(cmd):
            cur.append(ch); cur.append(cmd[i + 1]); i += 1
        elif ch in "'\"":
            q = ch; cur.append(ch)
        elif ch == "#" and (not cur or cur[-1] in " \t;&|("):
            # a comment runs to the end of the line (only at the start of a word: `a#b`, `$#`, `${#x}` are not comments)
            while i + 1 < len(cmd) and cmd[i + 1] != "\n":
                i += 1
        elif ch == "\n":
            out.append("".join(cur)); cur = []
        else:
            cur.append(ch)
        i += 1
    if q:
        raise ValueError("unbalanced quote")
    out.append("".join(cur))
    res, skip = [], None
    for ln in out:
        if skip is not None:
            if ln.strip() == skip:
                skip = None
            continue
        res.append(ln)
        m = HEREDOC.search(ln)
        if m:
            skip = m.group(2)
    return res


def _tokens(line):
    lex = shlex.shlex(line, posix=True, punctuation_chars=True)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    return list(lex)


def commands(cmd):
    """Return [(tokens, redirects)] per simple command: tokens with openers/assignments/wrappers stripped, and the
    targets of `>`, `>>`, `>|`, `&>`, `>&`, `<>` redirections found in that command (`exec 3>file` included:
    `exec` is stripped as a wrapper and the redirection stays)."""
    out = []
    for line in _lines(cmd):
        cur, redirs, pending = [], [], False
        for t in _tokens(line):
            is_punct = bool(t) and all(c in PUNCT for c in t)
            if is_punct and ">" in t:               # >, >>, >|, &>, >&, <> (read-write open) all write
                pending = True
            elif is_punct or t in ("{", "}"):
                pending = False
                if cur or redirs:
                    out.append((cur, redirs))
                cur, redirs = [], []
            elif pending:
                redirs.append(t); pending = False
            else:
                cur.append(t)
        if cur or redirs:
            out.append((cur, redirs))
    return [(strip_prefix(c), r) for c, r in out if c or r]


def segments(cmd):
    """Return a list of simple commands, each a token list, with openers/assignments/wrappers stripped."""
    return [c for c, _ in commands(cmd) if c]


def strip_prefix(seg):
    seg = list(seg)
    while seg and (ASSIGN.match(seg[0]) or seg[0] in WRAPPERS):
        w = seg.pop(0)
        if w == "env":
            while seg and (ASSIGN.match(seg[0]) or seg[0].startswith("-")):
                seg.pop(0)
    return seg


def prog(seg):
    return seg[0].rsplit("/", 1)[-1] if seg else ""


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


def native(p):
    """Windows (Git Bash): a command typed in bash names C:\\Users\\x as /c/Users/x; native Python needs C:/Users/x.
    Elsewhere (and for every other path) the argument is returned unchanged."""
    if os.name == "nt":
        m = re.match(r"^/([A-Za-z])(/.*)?$", p)
        if m:
            return m.group(1).upper() + ":" + (m.group(2) or "/")
    return p
