# Reaper

## Trunk-based development

All development in this repository is trunk-based: work lands on `main` directly. When asked to land, merge, or ship a change, commit it to `main` and push `main` to `origin`. Do not open a pull request or leave the work on a feature branch, and do not ask whether to open one. A local branch or worktree is fine while a change is in progress; fast-forward `main` to it when the change is done.

A push to `main` runs the CI workflow, and when CI passes, the Release workflow publishes that commit to every user through a GitHub release, the Homebrew cask, and the Sparkle appcast. So each commit on `main` must build and pass its tests on its own.

The Release workflow also commits `docs/appcast.xml` and `VERSION` to `main`. Fetch and rebase onto `origin/main` before each push.
