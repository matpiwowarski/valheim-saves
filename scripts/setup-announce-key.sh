#!/usr/bin/env bash
# One-time setup by the repo OWNER: lets players announce the join code and password on Discord
# without them ever being readable in this public repo.
#
#   1. creates an RSA key pair on this computer
#   2. stores the PRIVATE key as the repo secret ANNOUNCE_PRIVATE_KEY (via the GitHub CLI) and deletes it locally
#   3. writes the PUBLIC key to config/announce-public.pem (+ .xml for Windows PowerShell), commits and pushes it
#
# Needs: openssl (macOS / Git Bash have it), gh signed in with admin rights on the repo, perl.
# Run again any time to rotate the key.

set -eu
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"
fail() { printf '✖ %s\n' "$1" >&2; exit 1; }
ok()   { printf '✔ %s\n' "$*"; }

command -v openssl >/dev/null || fail "openssl is missing."
command -v perl >/dev/null || fail "perl is missing."
command -v gh >/dev/null || fail "Install the GitHub CLI first (brew install gh) and sign in: gh auth login"
gh auth status >/dev/null 2>&1 || fail "The GitHub CLI isn't signed in: gh auth login"
[ -z "$(git status --porcelain)" ] || fail "The repo has uncommitted changes; commit or undo them first."
REPO="$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')"

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
chmod 700 "$TMP"
openssl genrsa -out "$TMP/key.pem" 2048 2>/dev/null || fail "Could not create a key."
openssl rsa -in "$TMP/key.pem" -pubout -out "$TMP/pub.pem" 2>/dev/null || fail "Could not extract the public key."

gh secret set ANNOUNCE_PRIVATE_KEY --repo "$REPO" < "$TMP/key.pem" || fail "Could not set the repo secret (you need admin rights on $REPO)."
ok "Private key stored as the repo secret ANNOUNCE_PRIVATE_KEY (and deleted from this computer)."

mkdir -p config
cp "$TMP/pub.pem" config/announce-public.pem
# Same public key as XML for Windows PowerShell 5.1 (.NET Framework can't read PEM).
MOD_HEX="$(openssl rsa -pubin -in "$TMP/pub.pem" -modulus -noout | sed 's/^Modulus=//')"
MOD_B64="$(printf '%s' "$MOD_HEX" | perl -ne 'chomp; print pack("H*", $_)' | openssl base64 -A)"
EXP_DEC="$(openssl rsa -pubin -in "$TMP/pub.pem" -text -noout 2>/dev/null | sed -n 's/^Exponent: \([0-9]*\).*/\1/p')"
EXP_B64="$(perl -e 'my $e=shift; my $h=sprintf("%x",$e); $h="0$h" if length($h)%2; print pack("H*",$h)' "$EXP_DEC" | openssl base64 -A)"
printf '<RSAKeyValue><Modulus>%s</Modulus><Exponent>%s</Exponent></RSAKeyValue>\n' "$MOD_B64" "$EXP_B64" > config/announce-public.xml

git add config/announce-public.pem config/announce-public.xml
git commit --quiet -m "Set up encrypted Discord announcements (public key)"
git push --quiet || fail "Could not push the public key; run 'git push' later."
ok "Public key committed and pushed. Players can now run: ./saver announce --code <code> --password <pw>"
