#!/bin/bash
# Fetches GitHub data for the dfanso.github bar widget using the logged-in
# gh CLI. Prints two compact JSON lines: "graphql\t{...}" and "notifs\t[...]".
# Takes no input; on failure prints "error\t<reason>".
set -o pipefail

if ! command -v gh >/dev/null; then printf 'error\tnogh\n'; exit 0; fi

query='query {
  viewer {
    login
    contributionsCollection {
      contributionCalendar {
        totalContributions
        weeks { contributionDays { date contributionCount contributionLevel } }
      }
    }
  }
  mine: search(query: "is:pr is:open author:@me archived:false sort:updated-desc", type: ISSUE, first: 20) {
    issueCount
    nodes { ...pr }
  }
  reviews: search(query: "is:pr is:open review-requested:@me archived:false sort:updated-desc", type: ISSUE, first: 20) {
    issueCount
    nodes { ...pr }
  }
}
fragment pr on PullRequest {
  number title url isDraft reviewDecision updatedAt
  author { login }
  repository { nameWithOwner }
  commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
}'

if ! g=$(timeout 25 gh api graphql -f query="$query" 2>/dev/null | jq -c .); then
  printf 'error\tfetch\n'; exit 0
fi
printf 'graphql\t%s\n' "$g"

n=$(timeout 20 gh api 'notifications?per_page=30' 2>/dev/null \
  | jq -c '[.[] | {id, unread, reason, updated_at, type: .subject.type, title: .subject.title, url: .subject.url, repo: .repository.full_name}]') \
  && printf 'notifs\t%s\n' "$n"
exit 0
