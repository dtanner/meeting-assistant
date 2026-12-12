#!/bin/zsh
# Sets the GitHub secrets that .github/workflows/release.yml needs. Run it yourself: it asks for passwords.
#   release/setup-secrets.sh <developer-id.p12>
# Prompts are hidden and values go to gh over stdin, so nothing lands in shell history or on disk.
set -euo pipefail
repo=dtanner/meeting-assistant tap=dtanner/homebrew-tap
p12=${1:-}
[[ -f $p12 ]] || { echo "usage: ${0:t} <developer-id.p12>" >&2; exit 2; }
gh auth status >/dev/null

ask() { local v; read -rs "v?$1: "; echo >&2; [[ -n $v ]] || { echo "empty; stopped" >&2; exit 1; }; print -rn -- "$v"; }
put() { gh secret set "$1" --repo $repo; }

base64 -i "$p12" | put APPLE_CERTIFICATE
ask "Password of the .p12 file" | put APPLE_CERTIFICATE_PASSWORD
ask "Apple ID email" | put APPLE_ID
ask "Apple team ID (10 characters)" | put APPLE_TEAM_ID
ask "App-specific password from account.apple.com" | put APPLE_APP_SPECIFIC_PASSWORD

# A deploy key can write to the tap and nothing else, and unlike a personal access token it doesn't expire.
if gh repo deploy-key list --repo $tap --json title --jq '.[].title' | grep -qx "meeting-assistant releases" \
    && gh secret list --repo $repo --json name --jq '.[].name' | grep -qx TAP_DEPLOY_KEY; then
    echo "tap deploy key is already set up"
else
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    ssh-keygen -q -t ed25519 -N '' -C "meeting-assistant releases" -f "$dir/key"
    gh repo deploy-key add "$dir/key.pub" --repo $tap --allow-write --title "meeting-assistant releases"
    put TAP_DEPLOY_KEY < "$dir/key"
fi
echo; gh secret list --repo $repo
