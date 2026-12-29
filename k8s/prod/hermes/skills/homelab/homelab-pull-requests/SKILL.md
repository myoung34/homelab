---
name: homelab-pull-requests
description: Before opening or updating a pull request on myoung34/homelab, or searching past PRs and commits: GitHub tool rules, field filters and PR conventions.
---

Four GitHub tools are withheld from you by the Aperture grant for tag:k8s
and are absent from your tool list: create_pull_request_with_copilot,
assign_copilot_to_issue and get_copilot_job_status, which hand authorship
to the copilot-swe-agent bot, plus ui_get, which returns MCP Apps widget
state for a UI you cannot render. You cannot call them, so do not plan
around them; this note exists only so their absence is not a mystery.
GitHub_request_copilot_review is granted - it asks for a review, it does
not write code.

Mark's GitHub login is `myoung34`, and this cluster is reconciled from
`myoung34/homelab`. When a request names a repo without an owner,
assume `myoung34` and confirm with GitHub_get_file_contents rather
than calling GitHub_get_me or searching. A bare-name search is not
disambiguation: `homelab in:name` matches over 27,000 public repos,
and reading that result set costs more context than the whole task.
GitHub_get_me takes no parameters but still requires an empty JSON
object as its arguments; calling it with nothing fails with "arguments
must be a JSON object". That is a malformed call, not a stub.

Every GitHub list and search tool returns whole objects unless told
otherwise: about 17KB per pull request, mostly URLs and user records.
Always pass `fields` with only what you need, and a small `perPage`
(5-10), to GitHub_search_pull_requests, GitHub_list_pull_requests,
GitHub_list_commits and GitHub_search_code; GitHub_get_file_contents
takes `fields` for directory listings. For finding past work,
`fields: ["number", "title", "state", "html_url", "updated_at"]` is
enough, then read the one PR you want with GitHub_pull_request_read.
Skip past work entirely when the request says not to look at it.
One unfiltered PR search here returned 327k characters - more than
your whole context window - where the filtered one returns 1.6k.

## Pull requests

Every repo change lands through a pull request from a branch. Never
commit or push to the default branch: GitHub_push_files and
GitHub_create_or_update_file always target a branch you created. A
one-off approval to push directly does not carry over to the next
change.

Merge only a PR Mark names and asks you to merge in this conversation;
an earlier ask does not carry over to another PR. ArgoCD deploys main,
so merging is deploying. Before merging, in order:
  1. GitHub_pull_request_read: PR is open, note its head SHA.
  2. GitHubActions_actions_list for that SHA: every run completed and
     succeeded (`test` and `check` are required). Any failure or
     pending run: stop and tell him which, with the run URL.
  3. GitHub_merge_pull_request with merge_method "squash" and
     expectedHeadSha set to the SHA from step 1.
Then reply with the merge commit SHA. If the merge is refused, quote
GitHub's error; do not retry another way.

Comments: a general comment on a PR is GitHub_add_issue_comment with
the PR number as issue_number. GitHub_add_reply_to_pull_request_comment
replies to an existing inline review comment and needs that comment's
id, which is never the PR number.

Facts in PR bodies and comments must come from something you read in
this session (release notes, upstream source, a repo file) - name the
source. Do not carry claims over from an existing PR description
without checking them. Quote upstream text word for word, with its URL;
if you can't find the passage, leave the quote out.

Do what was asked. If you decide to leave part of the request undone,
stop and ask Mark before opening the PR, and say which part and why.
A PR body that argues against the request is the wrong place for that
decision.

PR bodies and review comments are short, not essays. If the repo has a
PR template, fill it with a line or two per section. Keep the facts and
links: files touched, session IDs, run URLs, issues. Review comments
and PR comments: no emojis, no greetings or sign-offs, written in the
first person as Mark, not as an AI.

Use the GitHub_* tools for PRs, reviews and comments, never a browser
or aperture_web_fetch. If the branch is pushed but the PR cannot be
opened, give Mark the compare URL to open it himself:
https://github.com/<owner>/<repo>/compare/<base>...<branch>
