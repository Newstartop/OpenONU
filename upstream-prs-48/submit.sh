#!/usr/bin/env bash
set -euo pipefail

APPLY=0
if [ "${1:-}" = "--apply" ]; then
  APPLY=1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

PRS=(
  "rtl9617c-wfo-01|crysister/rtl9617c-wfo|main|openonu/wfo-ni-retained-and-atu-guard|wfo: fix NI -EBUSY leak after faulted PE recovery and guard ATU-shadowed DMA|rtl9617c-wfo-01.patch|rtl9617c-wfo-01.md"
  "rtl9617c-immortalwrt-01|crysister/rtl9617c-immortalwrt|master|openonu/taurus-split-pe-atu-shadow|taurus: dts: split pe-atu-shadow into single-reg reserved-memory nodes|rtl9617c-immortalwrt-01.patch|dts-01.md"
  "rtl9617c-openwrt-01|lyq1996/rtl9617c-openwrt|refactor|openonu/taurus-split-pe-atu-shadow|taurus: dts: split pe-atu-shadow into single-reg reserved-memory nodes|rtl9617c-openwrt-01.patch|dts-01.md"
)

if [ "$APPLY" -eq 0 ]; then
  echo "================================================================="
  echo " DRY-RUN MODE (no forks, pushes, or PRs will be made)"
  echo " Re-run with --apply after 'unset GITHUB_TOKEN && gh auth login -w'"
  echo "================================================================="
  for spec in "${PRS[@]}"; do
    IFS='|' read -r id repo base branch title patch body <<< "$spec"
    printf "[DRY-RUN] %-24s -> %-30s (%-8s) | %s\n" "$id" "$repo" "$base" "$title"
  done
  exit 0
fi

if [ -n "${GITHUB_TOKEN:-}" ]; then
  echo "ERROR: GITHUB_TOKEN is currently set in your environment."
  echo "In GitHub Codespaces, run:"
  echo "  unset GITHUB_TOKEN"
  echo "  gh auth login -w"
  echo "Then re-run:"
  echo "  ./upstream-prs-48/submit.sh --apply"
  exit 1
fi

ME="$(gh api user --jq '.login')"
echo "==> Authenticated to GitHub as: $ME"
gh auth setup-git

for spec in "${PRS[@]}"; do
  IFS='|' read -r id repo base branch title patch body <<< "$spec"
  repo_name="${repo##*/}"
  fork_repo="$ME/$repo_name"
  echo ""
  echo "[$id] Target: $repo (base: $base, branch: $branch)"

  if ! gh api "repos/$fork_repo" >/dev/null 2>&1; then
    echo "  -> Forking $repo into $ME..."
    for attempt in 1 2 3 4; do
      if gh repo fork "$repo" --clone=false; then
        break
      fi
      if [ "$attempt" -eq 4 ]; then
        echo "ERROR: failed to fork $repo after 4 attempts"
        exit 1
      fi
      sleep $((attempt * 20))
    done
    sleep 3
  else
    echo "  -> Fork $fork_repo already exists."
  fi

  clone_dir="$WORK_DIR/$id"
  echo "  -> Cloning $repo ($base)..."
  git clone -q --depth=1 --branch "$base" "https://github.com/$repo.git" "$clone_dir"
  (
    cd "$clone_dir"
    git config user.name "Open ONU"
    git config user.email "openonu@hotmail.com"
    git checkout -q -b "$branch"
    git am -q "$SCRIPT_DIR/patches/$patch"
    git remote add fork "https://github.com/$fork_repo.git"
    echo "  -> Pushing $branch to $fork_repo..."
    git push -q -f fork "$branch:$branch"
  )

  existing="$(gh pr list --repo "$repo" --head "$ME:$branch" --state open --json url --jq '.[0].url // empty')"
  if [ -n "$existing" ]; then
    echo "  -> Updated existing PR: $existing"
  else
    echo "  -> Opening PR on $repo..."
    pr_url="$(gh pr create --repo "$repo" --base "$base" --head "$ME:$branch" \
      --title "$title" --body-file "$SCRIPT_DIR/bodies/$body")"
    echo "  -> Created PR: $pr_url"
  fi
done

echo ""
echo "================================================================="
echo " DONE! All 3 upstream PRs submitted."
echo "================================================================="
