# Pull Requests

Sign in to the GitHub CLI on this device. Open **Pull Requests** from the Zeron sidebar or a chat’s details panel. Paste a GitHub PR link, `owner/repo#number` or `owner/repo` in the inbox. The chat panel uses its linked PR when available.

## PR badges

Select the PR number beside a chat in the sidebar, in the composer toolbar or in Git Changes to open the PR in that chat. Hover over the chat to see the PR title. The Details panel also shows the check status when available. A review chat uses its saved PR. Other chats follow the PR for their branch.

Merged badges and action buttons follow **Settings → Appearance → Accent color**. Turn off **Accent color throughout** to use neutral text for links and inline code.

## Open PR links

Click a GitHub pull request link in a chat, PR description or comment to open it in a **Pull Requests** tab. Click the same link again to return to its tab. Links to changed files, checks and comments open their respective views. **Open on GitHub** and other web links follow your browser preference.

Zeron asks for `ui.replace` because the plugin wraps `@app/screens/shell/plugin_links`. The replacement runs with Zeron’s privileges. To restore the usual link behavior, turn off **Settings → Plugins → Pull Requests → Open GitHub PR links in Zeron**. You can still use the sidebar and the chat panel.

## Read a pull request

Click the PR number in the header to copy the digits. Use **Copy PR link** beside **Open on GitHub** to copy the PR URL from any tab. These actions use Zeron’s clipboard permission.

- **Overview** shows the description and one merge status badge. **Merge available on GitHub** means the API reports a block and says you can merge as an admin. Check GitHub’s requirements before merging. The plugin never overrides a block.
- **Code** expands the selected file’s parent folders in Zeron’s file tree. On a narrow panel, select **Show file tree**. Choose **Split** on a wide panel to compare both sides. Use the document icon to select patch text.
- **Activity** opens on **Timeline**. It shows commits, force-pushes, general comments, reviews and file discussions together. The tab count is GitHub’s comment count. Select **All threads** to see only code conversations or **Show in code** to jump to the diff. Reply, resolve and reopen actions update GitHub immediately.
- **Checks** appears when GitHub reports checks, including queued and running jobs. It groups jobs by workflow. Select a job, then expand a completed GitHub Actions step to read its log. Open annotations separately. For other providers, follow the check link.

The sidebar restores your last view when you return from a chat. In memory, the inbox stays fresh for five minutes and a PR for two minutes. Refresh checks GitHub immediately. The file index uses both commit IDs and stays cached for ten minutes. Code loads names in pages of 100 and fetches one patch at a time. It keeps up to 16 recent patches per index. Threads fetch messages when expanded on screen.

## Read the timeline

File and line comments appear under the review that started them. Replies stay with the original comment. Use the arrow beside a file to collapse or expand its thread.

A general comment shows **after** and the preceding commit when it is in the loaded history. Reviews and thread comments show **on** and the revision GitHub recorded. Select a short commit ID to open it on GitHub. Times are local. Commit times come from Git and can differ from push times.

Activity starts at the bottom of the latest 16 events. Conversations load as you scroll. Select **Load earlier activity** at the top for the preceding page or **Show more replies** in a long thread.

## Merge a pull request

**Merge** appears beside **Review** on open, non-draft PRs when your GitHub CLI account has write, maintain or admin access to the target repository. Check the source commit and target branch. The method picker uses your GitHub preference when available. **Confirm merge** merges on GitHub with your GitHub CLI account. A changed head or base stops the merge. For branches that use a merge queue, follow the link to GitHub.

## Leave comments

Select **+** beside a line or drag **+** across lines in the same diff hunk. You can also click a line and Shift-click the last line.

- **Comment on GitHub** sends that comment immediately. You can still comment on an unlocked PR with read access.
- **Start review** or **Add to review** saves a draft in Zeron. Open **Pending** from Code or Activity to edit drafts and select a decision. With no drafts, use **Activity → Drafts** for a summary or decision.

On an open PR with write access, choose **Preview review**, then **Post review on GitHub**. The plugin checks your access and both commits again before it posts. Without write access, use **Save draft** to keep notes in Zeron. You can read drafts for the previous diff. Drafts and viewed files use Zeron’s local plugin store.

## Review with Zeron

Select **Review**. Edit the prompt and use the default model or open Zeron’s model picker. The plugin offers the GitHub destination only on open PRs where you have write access. Otherwise, reviews stay in Zeron. Send to start a chat with the PR link and both commit IDs. Add any attachments in that chat.

- **Zeron only** keeps findings in the chat. This is the default. The selected model provider processes the review.
- **GitHub review** returns proposed inline comments to Zeron. Open **Resume review** or use **Pull Requests** in the review chat. Edit, select and preview findings before posting.

The chat tool `pr_review__open_pull_request` opens a PR in the current chat panel. Only the matching review chat can return drafts through `pr_review__draft_review`. That tool cannot publish.
