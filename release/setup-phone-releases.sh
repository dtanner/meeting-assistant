#!/bin/zsh
# Sets up releasing from GitHub, on a phone too, with .github/workflows/prepare-release.yml and tag-release.yml.
# Safe to run again.
#   release/setup-phone-releases.sh
set -euo pipefail
repo=dtanner/otto key_title="otto release tags"
gh auth status >/dev/null
me=$(gh api user --jq .id)

# Lists are read whole: grep -q would stop reading early, and under pipefail gh's broken pipe reads as no match.
only_main() {
    local policies=(${(f)"$(gh api repos/$repo/environments/$1/deployment-branch-policies --jq '.branch_policies[].name')"})
    (( ${policies[(Ie)main]} )) || gh api --silent -X POST repos/$repo/environments/$1/deployment-branch-policies -f name=main -f type=branch
}
branch_policy='"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}'

# Tagging publishes a release, so it waits for your approval: anyone who can push to main could change the workflow.
gh api --silent -X PUT repos/$repo/environments/release-tag --input - <<< \
    "{\"reviewers\": [{\"type\": \"User\", \"id\": $me}], \"prevent_self_review\": false, $branch_policy}"
only_main release-tag

# prepare-release.yml opens the PR with the workflow token. The setting also lets workflows approve PRs, which changes
# nothing here: the repo requires no reviews.
gh api --silent -X PUT repos/$repo/actions/permissions/workflow -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true

# The version tags ruleset lets only admins push version tags. Deploy keys get through too, and this one is the only
# deploy key with write access.
ruleset=$(gh api repos/$repo/rulesets --jq '.[] | select(.name == "version tags") | .id')
[[ -n $ruleset ]] || { echo "no ruleset named \"version tags\"; see the security PR" >&2; exit 1; }
gh api repos/$repo/rulesets/$ruleset --jq '{name, target, enforcement, conditions, rules,
    bypass_actors: ([.bypass_actors[] | select(.actor_type != "DeployKey")] + [{actor_id: null, actor_type: "DeployKey", bypass_mode: "always"}])}' \
    | gh api --silent -X PUT repos/$repo/rulesets/$ruleset --input -

keys=(${(f)"$(gh repo deploy-key list --repo $repo --json title --jq '.[].title')"})
tag_secrets=(${(f)"$(gh secret list --repo $repo --env release-tag --json name --jq '.[].name')"})
if (( ${keys[(Ie)$key_title]} )) && (( ${tag_secrets[(Ie)RELEASE_TAG_KEY]} )); then
    echo "tag deploy key is already set up"
else
    for id in $(gh repo deploy-key list --repo $repo --json id,title --jq ".[] | select(.title == \"$key_title\") | .id"); do
        gh repo deploy-key delete "$id" --repo $repo
    done
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    ssh-keygen -q -t ed25519 -N '' -C "$key_title" -f "$dir/key"
    gh repo deploy-key add "$dir/key.pub" --repo $repo --allow-write --title "$key_title"
    gh secret set RELEASE_TAG_KEY --repo $repo --env release-tag < "$dir/key"
fi

echo; echo "release-tag:"; gh secret list --repo $repo --env release-tag
