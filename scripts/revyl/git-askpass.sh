#!/usr/bin/env bash
# Git invokes this helper; never run it with shell tracing enabled.
case "$1" in
  *Username*) printf '%s\n' 'x-access-token' ;;
  *Password*) printf '%s\n' "${SENKO_BUILD_GITHUB_TOKEN:?Missing build token}" ;;
  *) exit 1 ;;
esac
