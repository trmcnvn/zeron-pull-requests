# PR Review

Open **PR Review** from the Zeron sidebar or the details panel of a chat. The panel uses the chat's pull request when it can. Paste a GitHub PR link, `owner/repo#number`, or `owner/repo` in the inbox. GitHub CLI must be signed in on this device.

A Zeron agent can open a PR in the current chat panel with `pr_review__open_pull_request`. It accepts the same PR links, including links to files, checks and review threads.

- **Code** shows a unified or split diff. Hover over a line and click **+** to save a local draft. Select a thread to read it beside the diff or inline in a narrow panel. Use the document icon to select plain patch text.
- **Comments** shows open, resolved and outdated threads. **Discussion** shows general comments and reviews. Reply, resolve and reopen actions change GitHub immediately.
- **Checks** shows failures first. Select a check to see its annotations, workflow steps and durations. Select **Show log** to request the last 100 lines from GitHub Actions.
- **Review** lets you select draft comments, add a summary and preview the result. If you submit only inline comments, the preview includes a short default summary. **Post review on GitHub** sends it under your GitHub CLI account. A changed head or base stops the post. You can still read drafts for the previous diff.

## Review with Zeron

Select a model or use your Zeron default, edit the prompt and start a chat. The selected agent receives the PR URL and commit IDs with instructions to read the PR and keep GitHub unchanged.

- **Zeron only** keeps the results in the chat. This is the default. The model provider still processes the review.
- **GitHub review** asks the agent to return draft comments through `pr_review__draft_review`. Use **Resume review** or open **PR Review** from the review chat. Edit and select findings, preview them and post when ready. Only the matching review chat can return findings for the requested head. The tool cannot publish.

Drafts and viewed files use Zeron's local plugin store. This plugin leaves the built-in GitHub integration and link handling unchanged.
