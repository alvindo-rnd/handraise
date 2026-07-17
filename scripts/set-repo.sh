#!/usr/bin/env bash
# Swap the placeholder GitHub URLs for real ones once you know the repo slug.
#
#   Usage:  scripts/set-repo.sh <owner>/<repo>
#   Example: scripts/set-repo.sh alvindo/handraise
#
# Fills in:
#   - README.md         the connection-tester link  -> GitHub Pages URL
#   - docs/index.html   the footer "GitHub" link     -> repo URL
#
# Idempotent-ish: it only rewrites the known placeholders, so re-running with a
# different slug after you've already set one will NOT find them. If you need to
# change the slug later, edit the two lines by hand or `git checkout` first.
set -euo pipefail

slug="${1:-}"
if [[ -z "$slug" || "$slug" != */* ]]; then
  echo "usage: $0 <owner>/<repo>   (e.g. alvindo/handraise)" >&2
  exit 2
fi
owner="${slug%%/*}"
repo="${slug##*/}"

# GitHub Pages URL: a repo literally named <owner>.github.io serves at the root;
# every other repo serves a project site under /<repo>/.
if [[ "$repo" == "${owner}.github.io" ]]; then
  pages_url="https://${owner}.github.io/"
else
  pages_url="https://${owner}.github.io/${repo}/"
fi
repo_url="https://github.com/${owner}/${repo}"

# Move to the repo root regardless of where the script is called from.
cd "$(dirname "$0")/.."

changed=0

if grep -q "https://YOUR-GITHUB-PAGES-URL/" README.md; then
  LC_ALL=C sed -i '' "s|https://YOUR-GITHUB-PAGES-URL/|${pages_url}|g" README.md
  echo "README.md        tester link  -> ${pages_url}"
  changed=1
else
  echo "README.md        (placeholder already replaced, skipped)"
fi

if grep -q '<a id="repo-link" href="#">GitHub</a>' docs/index.html; then
  LC_ALL=C sed -i '' "s|<a id=\"repo-link\" href=\"#\">GitHub</a>|<a id=\"repo-link\" href=\"${repo_url}\">GitHub</a>|" docs/index.html
  echo "docs/index.html  GitHub link  -> ${repo_url}"
  changed=1
else
  echo "docs/index.html  (placeholder already replaced, skipped)"
fi

echo
if [[ "$changed" == 1 ]]; then
  echo "Done. Review with:  git diff"
  echo "Then commit:        git add -A && git commit -m 'Set repo URLs (${slug})'"
else
  echo "Nothing to change — placeholders were already filled."
fi
