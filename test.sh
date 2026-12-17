#!/bin/sh
# Tests for git-rule-hooks. Everything happens in throwaway repos under a temp dir.
# Run with:  sh test.sh      or, to try another shell:  HOOKS_SH=dash sh test.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The repos below must not depend on, or touch, whoever is running this.
: > "$tmp/gitconfig"
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_DIR GIT_WORK_TREE

# With HOOKS_SH set, a copy of the script with that shell on its first line is tested,
# so the hooks run under it too.
if [ -n "${HOOKS_SH:-}" ]; then
  mkdir "$tmp/bin"
  sed "1s|.*|#!/usr/bin/env $HOOKS_SH|" "$here/git-rule-hooks" > "$tmp/bin/git-rule-hooks"
  chmod +x "$tmp/bin/git-rule-hooks"
  hc="$tmp/bin/git-rule-hooks"
else
  hc="$here/git-rule-hooks"
fi

GOOD=me@users.noreply.github.com
count=0 failed=0

result() { # result <got> <want> <description>
  count=$((count + 1))
  if [ "$1" = "$2" ]; then
    echo "ok    $3"
  else
    failed=$((failed + 1))
    echo "FAIL  $3"
    sed 's/^/        /' "$tmp/out"
  fi
}
# expect <ok|no> <description> <command...>: the command must succeed (ok) or be refused (no).
expect() {
  want=$1 desc=$2
  shift 2
  if "$@" > "$tmp/out" 2>&1; then got=ok; else got=no; fi
  result $got "$want" "$desc"
}
# said <text>: the command before it must have printed this.
said() {
  if grep -qF -- "$1" "$tmp/out"; then got=ok; else got=no; fi
  result $got ok "  and says: $1"
}

repo() { # repo <name> [email]: a fresh repo with the hooks in, and cd into it
  git init -q -b main "$tmp/$1"
  cd "$tmp/$1" || exit 1
  git config user.name Tester
  git config user.email "${2:-$GOOD}"
  "$hc" install > /dev/null
}
rules() { printf '%s\n' "$@" > .git-rules; }
commit() { git add -A && git commit -q -m "$1"; }

repo plain
echo hi > a.txt
expect ok "no .git-rules, commit goes through" commit one
git init -q --bare "$tmp/plain.git"
git remote add origin "$tmp/plain.git"
expect ok "no .git-rules, push goes through" git push -q origin main

repo email someone@example.com
rules 'email = *@users.noreply.github.com'
expect no "commit with the wrong email is refused" commit one
said "someone@example.com"
said "email = *@users.noreply.github.com"
git config user.email "$GOOD"
expect ok "commit with the right email goes through" commit one
echo more > b.txt
git add b.txt
expect no "--author with the wrong email is refused" git commit -q -m two --author "Other <other@example.com>"
said "other@example.com"
rules 'email = *@users.noreply.github.com' 'email = other@example.com'
expect ok "a second email line allows it" git commit -q -m two --author "Other <other@example.com>"

repo block
rules '# keep these out' 'block = .env' 'block = *.pem   # keys' 'block = secrets/token.txt' 'block = private notes.txt'
echo ok > readme.txt
expect ok "a file no rule names goes through" commit one
mkdir -p secrets config
echo x > secrets/token.txt
expect no "blocked file is refused by full path" commit two
said "secrets/token.txt (block = secrets/token.txt)"
git rm -q --cached secrets/token.txt
mv secrets/token.txt token.txt
expect ok "the same name somewhere else is fine" commit two
echo x > config/.env
expect no "blocked file is refused by basename" commit three
said "config/.env (block = .env)"
git rm -q --cached config/.env && rm config/.env
echo x > "config/my key.pem"
expect no "blocked file with a space in its name is refused" commit three
said "config/my key.pem (block = *.pem)"
git rm -q --cached "config/my key.pem" && rm "config/my key.pem"
echo x > "private notes.txt"
expect no "a pattern with a space in it works" commit three
git rm -q --cached "private notes.txt" && rm "private notes.txt"
echo x > "my notes.txt"
expect ok "a file with a space that no rule names goes through" commit three

repo unblock
echo x > old.pem
commit one
rules 'block = *.pem'
git rm -q old.pem
expect ok "deleting a blocked file is allowed" commit two

repo push
rules 'remote = github.com/yourname/*'
for url in https://github.com/yourname/site.git https://github.com/yourname/site \
  git@github.com:yourname/site.git ssh://git@github.com/yourname/site.git \
  https://someone:token@github.com/yourname/site.git; do
  expect ok "push allowed: $url" "$hc" pre-push origin "$url"
done
for url in https://github.com/someone-else/site.git git@github.com:someone-else/site.git \
  git@gitlab.com:yourname/site.git https://example.com/github.com/yourname/site.git; do
  expect no "push refused: $url" "$hc" pre-push origin "$url"
done
said "example.com/github.com/yourname/site"

repo realpush
git init -q --bare "$tmp/allowed.git"
git init -q --bare "$tmp/elsewhere.git"
git remote add origin "$tmp/allowed.git"
git remote add other "$tmp/elsewhere.git"
rules 'remote = */allowed'
commit one
expect ok "a real push to the allowed remote goes through" git push -q origin main
expect no "a real push to another remote is refused" git push -q other main
said "remote = */allowed"
expect no "  and nothing arrived there" git --git-dir "$tmp/elsewhere.git" rev-parse -q --verify main

repo branch
rules 'branch = !main'
echo x > a.txt
expect no "branch = !main refuses a commit on main" commit one
said "branch  main (branch = !main)"
git checkout -q -b work
expect ok "and allows one on another branch" commit one
rules 'branch = feature/*'
echo y > b.txt
expect no "branch = feature/* refuses a commit on work" commit two
git checkout -q -b feature/thing
expect ok "and allows one on feature/thing" commit two

repo typo
rules 'emial = *@users.noreply.github.com'
echo x > a.txt
expect no "an unknown key refuses the commit" commit one
said "unknown key 'emial'"
rules 'block'
expect no "a line with no = refuses the commit" commit one

repo crlf
printf 'email = *@example.org\r\nblock = *.pem\r\n' > .git-rules
echo x > a.txt
expect no "a .git-rules with CRLF line endings still works" commit one
said "(email = *@example.org)"

git init -q -b main "$tmp/foreign"
cd "$tmp/foreign" || exit 1
printf '#!/bin/sh\necho mine\n' > .git/hooks/pre-push
expect no "install will not replace a hook it did not write" "$hc" install
expect no "  and leaves nothing half done" test -e .git/hooks/pre-commit
expect ok "  and the hook is untouched" grep -q "echo mine" .git/hooks/pre-push
rm .git/hooks/pre-push
"$hc" install > /dev/null
printf '#!/bin/sh\necho mine\n' > .git/hooks/pre-push
expect ok "uninstall runs" "$hc" uninstall
expect no "  and removes its own hook" test -e .git/hooks/pre-commit
expect ok "  and leaves the other one" grep -q "echo mine" .git/hooks/pre-push
expect ok "install --force replaces it" "$hc" install --force
expect no "  and it is gone" grep -q "echo mine" .git/hooks/pre-push

git init -q -b main "$tmp/copied"
cd "$tmp/copied" || exit 1
git config user.name Tester
git config user.email someone@example.com
expect ok "install --copy runs" "$hc" install --copy
expect ok "  and puts the script in the hooks folder" test -x .git/hooks/git-rule-hooks
rules 'email = *@users.noreply.github.com'
expect no "  and the copied hook refuses a wrong email" commit one
"$hc" uninstall > /dev/null
expect no "uninstall takes the copy away too" test -e .git/hooks/git-rule-hooks

repo check someone@example.com
git remote add origin https://gitlab.com/yourname/site.git
rules 'email = *@users.noreply.github.com' 'remote = github.com/yourname/*' 'block = .env'
echo x > .env
git add .env
expect no "check reports what would be refused" "$hc" check
said "email   someone@example.com"
said "remote  origin goes to gitlab.com/yourname/site"
said "block   .env"
git rm -q --cached .env
git config user.email "$GOOD"
git remote set-url origin git@github.com:yourname/site.git
expect ok "check is quiet when everything is in order" "$hc" check
said "all clear"

repo init
git remote add origin git@github.com:yourname/site.git
expect ok "init writes a starter .git-rules" "$hc" init
expect ok "  with the repo's email" grep -qx "email  = $GOOD" .git-rules
expect ok "  and its origin" grep -qx "remote = github.com/yourname/site" .git-rules
expect ok "  which check accepts" "$hc" check
expect no "init will not overwrite a .git-rules" "$hc" init

echo
if [ $failed -eq 0 ]; then echo "$count tests, all passed"; else echo "$count tests, $failed failed"; exit 1; fi
