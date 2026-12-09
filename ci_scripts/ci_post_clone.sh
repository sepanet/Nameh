#!/bin/sh
# Xcode Cloud runs this right after cloning. The Xcode project is not in git (XcodeGen makes it from project.yml),
# so it is generated here. Harmless for the GitHub workflows, which never run this file.
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"
# The build number is the commit count, so the full history is needed.
git fetch --unshallow --quiet 2>/dev/null || true
brew install xcodegen
xcodegen generate
