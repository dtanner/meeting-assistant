#!/bin/zsh
# Sets the GitHub secrets that .github/workflows/release.yml needs, in the repo's release environment, which only
# version tags can use. Run it yourself: it asks for passwords.
#   release/setup-secrets.sh <developer-id.p12>
# Prompts are hidden and nothing you type lands in shell history or on disk. Safe to run again.
set -euo pipefail
repo=dtanner/otto tap=dtanner/homebrew-tap env=release
p12=${1:-}
[[ -f $p12 ]] || { echo "usage: ${0:t} <developer-id.p12>" >&2; exit 2; }
[[ -t 0 ]] || { echo "run it in a terminal: it asks for passwords" >&2; exit 2; }
gh auth status >/dev/null
gh api --silent -X PUT repos/$repo/environments/$env

ask() { read -rs "REPLY?$1: "; echo; [[ -n $REPLY ]] || { echo "empty; stopped" >&2; exit 1; } }
put() { print -rn -- "$2" | gh secret set "$1" --repo $repo --env $env; }

# Everything is checked before anything is uploaded. /usr/bin/openssl reads the old ciphers Keychain Access exports with.
while true; do
    ask "Password of the .p12 file"; p12_password=$REPLY
    if key=$(print -r -- "$p12_password" | /usr/bin/openssl pkcs12 -in "$p12" -nocerts -nodes -passin stdin 2>/dev/null); then break; fi
    echo "That password does not open $p12. Try again, or ctrl-c to stop."
done
[[ $key == *"PRIVATE KEY"* ]] || { echo "$p12 has no private key; export the certificate from My Certificates" >&2; exit 1; }
unset key
echo "The .p12 password is right."

while true; do
    ask "Apple ID email"; apple_id=$REPLY
    ask "Apple team ID (10 characters)"; team=$REPLY
    ask "App-specific password from account.apple.com"; app_password=$REPLY
    echo "Checking with Apple..."
    if out=$(xcrun notarytool history --apple-id "$apple_id" --team-id "$team" --password "$app_password" 2>&1); then break; fi
    print -r -- "$out"
    echo "Apple did not accept these. Try again, or ctrl-c to stop."
done
echo "Apple accepted the login."

put APPLE_CERTIFICATE "$(base64 -i "$p12")"
put APPLE_CERTIFICATE_PASSWORD "$p12_password"
put APPLE_ID "$apple_id"
put APPLE_TEAM_ID "$team"
put APPLE_APP_SPECIFIC_PASSWORD "$app_password"

# A deploy key can write to the tap and nothing else, and unlike a personal access token it doesn't expire.
# Lists are read whole: grep -q would stop reading early, and under pipefail gh's broken pipe reads as no match.
tap_keys=(${(f)"$(gh repo deploy-key list --repo $tap --json title --jq '.[].title')"})
env_secrets=(${(f)"$(gh secret list --repo $repo --env $env --json name --jq '.[].name')"})
if (( ${tap_keys[(Ie)meeting-assistant releases]} )) && (( ${env_secrets[(Ie)TAP_DEPLOY_KEY]} )); then
    echo "tap deploy key is already set up"
else
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    # A key from before the environment can't be read back, so replace it.
    for id in $(gh repo deploy-key list --repo $tap --json id,title --jq '.[] | select(.title == "meeting-assistant releases") | .id'); do
        gh repo deploy-key delete "$id" --repo $tap
    done
    ssh-keygen -q -t ed25519 -N '' -C "meeting-assistant releases" -f "$dir/key"
    gh repo deploy-key add "$dir/key.pub" --repo $tap --allow-write --title "meeting-assistant releases"
    put TAP_DEPLOY_KEY "$(<"$dir/key")"
fi

# Secrets set before the environment existed were readable by any workflow run, on any branch.
repo_secrets=(${(f)"$(gh secret list --repo $repo --json name --jq '.[].name')"})
for name in APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_ID APPLE_TEAM_ID APPLE_APP_SPECIFIC_PASSWORD TAP_DEPLOY_KEY; do
    if (( ${repo_secrets[(Ie)$name]} )); then gh secret delete $name --repo $repo; fi
done
echo; gh secret list --repo $repo --env $env
