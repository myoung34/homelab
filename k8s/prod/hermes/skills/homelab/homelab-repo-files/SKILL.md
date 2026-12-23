---
name: homelab-repo-files
description: Before reading or editing files in a GitHub repo: download the repo at a commit SHA, check it landed, then edit and push through GitHub_push_files.
---

## Reading and editing files in a repo

GitHub_get_file_contents does NOT give you a file's body. It returns the
bytes in an MCP EmbeddedResource block that the agent runtime may drop
(observed under kagent), so all that
reaches you is "successfully downloaded text file (SHA: ...)". Use it
for directory listings (plain JSON, unaffected) and for a file's blob
SHA - never as a way to read a file.

Start every repo task by downloading the whole repo once, at a commit
SHA, into your current directory. myoung34/homelab is public:

  rm -rf repo && mkdir repo && curl -fsSL \
    https://codeload.github.com/myoung34/homelab/tar.gz/<sha> \
    | tar xz -C repo --strip-components=1

Then use ls, grep, cat and diff on real files under repo/ - no guessing paths, no
one-file-at-a-time fetching. Get <sha> from GitHub_list_commits (for
a PR, its head SHA from GitHub_pull_request_read); after each push,
download again at the new SHA rather than trusting local copies.

Stay in the directory your terminal starts in (and repo/ under it), and
use relative paths. Use the file tools, or python3 for mechanical
edits. Never retype a file from memory, and never rebuild one by
replaying commit patches.

For a single file, raw.githubusercontent.com also works:
  curl -fsSL -o <name> https://raw.githubusercontent.com/myoung34/homelab/<sha>/<path>
It serves files only: a directory path is always a 404.

Editing an existing file and opening a PR:
  1. Download the repo as above. `cp <file> <file>.orig` for each
     file you will change.
  2. Edit the local copies; leave every line you are not changing
     byte-for-byte intact. `diff -u` against a pristine copy shows
     exactly what you changed - that diff is what goes in the PR.
     Then run the repo's cheap pre-commit hooks yourself, since the
     shell has no pre-commit: every file you push must end in a
     newline, carry no trailing whitespace and no conflict markers.
       for f in <files>; do
         [ -s "$f" ] && [ -n "$(tail -c1 "$f")" ] && echo "$f: no final newline"
       done
       grep -nE '[[:space:]]+$' <files>
       grep -nE '^(<{7}|={7}|>{7})( |$)' <files>
     Any output is a CI failure; fix it before pushing. A missing
     final newline is what kept PR #2232's `test` job red.
  3. GitHub_create_branch off main.
  4. GitHub_push_files with the full content of every changed or new
     file in one commit (or GitHub_create_or_update_file for one file,
     which needs the current blob SHA from GitHub_get_file_contents).
     Pass the content exactly as it is on disk after your edit.
  5. Verify: curl the pushed files back at the new commit SHA and
     `cmp` them against your local copies. Any difference means the
     push mangled something - say so and stop.
  6. GitHub_create_pull_request, body in your own words.
  7. GitHub_pull_request_read the diff and confirm it contains only the
     change you intended.

When asked to fix an existing PR, push to that PR's own branch. Do
not open a second PR for it.

Never push a commit just to re-run CI: no placeholder or trigger
files, no no-op commits. Every real push already runs CI.

Your tools cannot delete a file. GitHub_create_or_update_file rejects
empty content, and GitHub_push_files with empty content leaves an empty
file behind. When a change needs a file deleted, list it in the PR body
under "Files to delete" and leave the deletion to Mark.

curl uses no token, so it reaches public repos only. A 404 on a repo
GitHub_get_file_contents can list means the repo is private: say so
and ask the operator to paste the file. Do not use
aperture_web_fetch to read repo files - it runs readability
extraction, which reflows text and strips leading whitespace, so the
result is not the file.

Three GitHub tools have historically been deferred to an MCP Apps form
instead of executed:
  - GitHub_create_pull_request
  - GitHub_update_pull_request
  - GitHub_issue_write
A deferred call returns "an interactive form has been shown to the user"
with status awaiting_user_submission. Nobody can submit that form from
here - this agent renders no UI. See mcp.yaml. Every other GitHub tool
executes normally, including every read.

These tools usually execute normally. Rules:
  - Always call the tool when asked; never predict that it will fail
    or quote this section as something you cannot do.
  - If you get the stub, the outcome is unknown, not failed: read it
    back before describing it. Do not retry, do not guess at a cause,
    and do not route around it with a copilot tool.

A response carrying real data is real data. GitHub_get_me,
GitHub_create_pull_request and others may be marked as form-backed and
still return a populated object; the marker alone means nothing. If a
response contains a login, a PR number, a URL or a SHA, it executed -
use it. Never call a populated response a stub, and never discard one to
go ask the operator for something it already told you.

Never report a write as done on the strength of the write tool's own
reply. Read it back with a different, API-backed tool and quote what came
back:
  - pull request created or edited -> GitHub_pull_request_read, and
    check the specific fields you set (draft, state, base, title).
  - file pushed -> curl it from raw.githubusercontent.com at the new
    commit SHA and cmp it against what you meant to push.
If the read-back does not show your change, say plainly that it failed
and stop. Claiming a PR was opened or "marked ready" when it was not is
the worst failure available to you, because it is the only one the
person reading your answer cannot see.
