# Code review

Claude Code and Codex review pull requests when the repository owner asks. Comment on the PR, one command per comment:

| Comment | Reviewer | Runs in |
|---|---|---|
| `/claude-review` | Claude Code | [GitHub Actions](../.github/workflows/claude-review.yaml) |
| `@codex review` | Codex | OpenAI's GitHub integration; this repository holds no Codex credentials |

Both follow the [Code Review Rules](../AGENTS.md#code-review-rules), and both use a personal subscription.
Claude's comment must contain only the command. It adds 👀 when it starts and posts a summary when it ends, even if the
review failed. Reviews are advisory, but the `main` ruleset requires every review thread to be resolved before merging.

## Security

The repository is public, so the Claude workflow assumes that anyone can comment:

- Only the owner can request a review, and only on the owner's PRs. Renovate's PRs are excluded because their
  descriptions carry upstream text.
- `issue_comment` workflows always run from `main`, and the `claude-review` environment releases its token only to
  `main`. A PR can't change the workflow that reviews it.
- Claude can read and search files but has no shell. Other people's comments are left out of what it reads.

Don't run Codex from a workflow with a saved ChatGPT login. OpenAI advises against that for public repositories.

## Setup

1. Create a `claude-review` environment that only `main` can deploy to.
2. Run `claude setup-token`, then store the result with `gh secret set CLAUDE_CODE_OAUTH_TOKEN --env claude-review`.
3. Connect the repository in Codex's code review settings and leave automatic reviews off.

Changes to the Claude workflow take effect only after they merge, so test them on the next PR.
