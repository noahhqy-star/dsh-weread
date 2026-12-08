#!/usr/bin/env bash
set -euo pipefail

package=$(node -p 'require("./package.json").name')
registry=https://registry.npmjs.org
latest=$(npm view "$package@latest" --json --prefer-online --registry="$registry")
if ! jq -e --arg version "$VERSION" --arg sha "$GITHUB_SHA" \
  '.version == $version and .gitHead == $sha' <<< "$latest" > /dev/null; then
  echo "npm latest has moved. Skipping GitHub Release for $VERSION."
  exit 0
fi

tag="v$VERSION"
work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT
filename=$(npm pack "$package@$VERSION" --ignore-scripts --json --pack-destination="$work_dir" --registry="$registry" | jq -er '.[0].filename')
asset="$work_dir/weread-$VERSION.tgz"
if [[ "$filename" != "${asset##*/}" ]]; then
  mv -- "$work_dir/$filename" "$asset"
fi

# A versioned source install reads package.json from this tag. Keep main untouched.
npm pkg set "version=$VERSION"
git add -- package.json
tree=$(git write-tree)
source_date=$(git show -s --format=%cI "$GITHUB_SHA")
release_commit=$(GIT_AUTHOR_DATE="$source_date" GIT_COMMITTER_DATE="$source_date" \
  git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit-tree "$tree" -p "$GITHUB_SHA" -m "发布 $tag")
ref="refs/tags/$tag"
remote_commit=$(git ls-remote origin "$ref" | cut -f1)
if [[ -z "$remote_commit" ]]; then
  git push origin "$release_commit:$ref"
elif [[ "$remote_commit" != "$release_commit" ]]; then
  echo "::error::$tag already points to a different commit"
  exit 1
fi

if ! gh release view "$tag" --json isDraft > "$work_dir/release.json"; then
  gh release create "$tag" --verify-tag --draft --title "$tag 微信读书" \
    --notes "安装包与 npm 上的 $package@$VERSION 一致。"
  printf '{"isDraft":true}\n' > "$work_dir/release.json"
fi

if jq -e '.isDraft' "$work_dir/release.json" > /dev/null; then
  gh release upload "$tag" "$asset" --clobber
  gh release edit "$tag" --draft=false --latest
else
  gh release download "$tag" --pattern "${asset##*/}" --output "$work_dir/published.tgz"
  cmp "$asset" "$work_dir/published.tgz"
fi
