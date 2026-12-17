# git-rule-hooks

Git hooks that check a commit or a push against a short rules file, and refuse the ones that break it.

Some repos have rules that are easy to break by accident. Commits have to carry a no-reply
email and not a real one, pushes should only ever go to one place, and a few files must never
be committed. git-rule-hooks turns rules like those into git hooks, so git itself refuses.

It is one shell script. There is nothing to build and nothing to install besides git.

## Use it

Put this repo anywhere. Then, inside the repo you want to guard:

```
/path/to/git-rule-hooks init       # writes a starter .git-rules from this repo's email and origin
/path/to/git-rule-hooks install    # adds the pre-commit and pre-push hooks
```

The rules are in `.git-rules` at the top of the repo. One `key = pattern` per line:

```
email  = *@users.noreply.github.com
remote = github.com/yourname/*
block  = .env
block  = *.pem
branch = !main
```

- `email` is what the author and committer email must look like.
- `remote` is where pushes may go. Write it as `host/owner/repo`. The https and ssh
  addresses of the same repo both match it.
- `block` is a file that must not be committed. It is tried against the whole path and
  against the file name alone, so `.env` catches `config/.env` too.
- `branch = !main` refuses commits made straight onto main. Without the `!` it works the
  other way round: `branch = feature/*` allows commits only on those branches.

Any key can be repeated. For `email`, `remote` and `branch`, matching one line is enough.
`#` starts a comment.

When a rule is broken, git stops and says which one:

```
$ git commit -m "add config"
git-rule-hooks: refused by .git-rules
  email   someone@example.com (email = *@users.noreply.github.com)
  block   config/.env (block = .env)
```

Two more commands:

```
git-rule-hooks check        # say what would be refused right now, without committing or pushing
git-rule-hooks uninstall    # take the hooks out again
```

`check` looks at every tracked file and every remote, so it also finds things that were
already wrong before the hooks went in.

The hooks call the script where it sits. If you would sooner the repo did not depend on that,
`install --copy` puts a copy of the script in the hooks folder. `install` will not replace a
hook it did not write unless you add `--force`.

## How it works

`install` writes two three-line hooks that call back into the script.

`pre-commit` asks git who the author and committer are, which branch is checked out and which
files are staged, and holds each against the rules. Deleting a blocked file is allowed, so you
can get one out again.

`pre-push` gets the address git is about to push to. It strips that down to
`host/owner/repo` (no `https://`, no `git@`, no `.git`) and matches it against the `remote`
lines.

Patterns are shell globs, matched with `case`. `*` also matches `/`.

A repo with no `.git-rules` is left alone. A `.git-rules` with a key the script does not know stops
every commit until it is fixed, so that a typo cannot quietly switch a rule off.

## Limits

- This guards against accidents. It is not a lock: `--no-verify` skips the hooks, and hooks
  are not part of a clone, so every clone needs its own `install`.
- git runs `pre-commit` for `git commit`. Commits made another way (a clean merge, a rebase,
  a cherry-pick) are not looked at, though pushing them still is.
- File names with a newline in them are not supported.
- Matching is case-sensitive, host names included.
- I have run it under Git Bash on Windows (bash and dash). It is written to plain POSIX sh
  and should behave the same on Linux and macOS, but I have not run it there yet.

## Tests

```
sh test.sh
```

It builds throwaway repos in a temp folder and tries each rule against real commits and
pushes. `HOOKS_SH=dash sh test.sh` runs the script and its hooks under another shell.
