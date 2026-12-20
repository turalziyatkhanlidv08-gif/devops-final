#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"

require gh git
cd "$ROOT"

log "GitHub login"
if ! gh auth status > /dev/null 2>&1; then
  gh auth login --hostname github.com --git-protocol https --web --scopes "workflow,read:packages,write:packages"
fi
gh auth setup-git
gh auth status
OWNER="$(github_owner)"

log "Git identity"
git config --global --add safe.directory /work/devops-final
git config --global init.defaultBranch main
git config --global user.name > /dev/null || git config --global user.name "$OWNER"
git config --global user.email > /dev/null || git config --global user.email "$OWNER@users.noreply.github.com"

log "Private repository"
if ! gh repo view "$OWNER/$REPO_NAME" > /dev/null 2>&1; then
  gh repo create "$OWNER/$REPO_NAME" --private --description "DevOps final: Terraform, Kubespray, ArgoCD, Helm, GitHub Actions, Vault, ELK, Prometheus, Velero" > /dev/null
fi
gh repo view "$OWNER/$REPO_NAME" --json url,visibility -q '"\(.url) visibility=\(.visibility)"'

[ -d .git ] || git init -q
git remote get-url origin > /dev/null 2>&1 || git remote add origin "https://github.com/$OWNER/$REPO_NAME.git"
git add -A
git diff --cached --quiet || git commit -q -m "Initial project structure [skip ci]"
git branch -M main
git push -u origin main
ok "pushed to https://github.com/$OWNER/$REPO_NAME"
