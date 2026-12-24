#!/usr/bin/env bash
# Publishes a package from packages/. The .pubignore of the main package hides
# that folder from pub, so this works on a copy of the last commit.
#
#   tool/publish_package.sh wordpress_client_flutter            # only checks
#   tool/publish_package.sh wordpress_client_flutter --publish  # for real
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:?name of a folder in packages/}
[[ -f packages/$name/pubspec.yaml ]] || { echo "no such package: $name" >&2; exit 1; }
[[ -z $(git status --porcelain "packages/$name") ]] || { echo "commit your changes first" >&2; exit 1; }

copy=$(mktemp -d)
trap 'rm -rf "$copy"' EXIT
git archive "HEAD:packages/$name" | tar -x -C "$copy"
# Against the published dependencies, as users get them.
find "$copy" -name pubspec_overrides.yaml -delete
cd "$copy"
flutter pub get
flutter analyze lib test
flutter test
rm -rf build .dart_tool pubspec.lock example/build example/.dart_tool
if [[ ${2:-} == --publish ]]; then
  dart pub publish --force
else
  dart pub publish --dry-run
fi
