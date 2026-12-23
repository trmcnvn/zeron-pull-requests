local Badge = require("@ds/badge")
local Github = require("./github")
local U = require("./ui")

local function status(pr)
	if pr.state == "MERGED" then return Badge.PullRequest { state = "merged", size = "md" } end
	if pr.state == "CLOSED" then return U.badge("Closed") end
	if pr.isDraft then return U.badge("Draft") end
	local rollup = Github.rollup(pr)
	local checks = rollup and Github.status(rollup)
	if checks == "failed" then return U.badge("Checks failed", "danger", "close-circle") end
	if pr.mergeable == "CONFLICTING" or pr.mergeStateStatus == "DIRTY" then return U.badge("Merge conflicts", "danger") end
	if pr.isInMergeQueue then return U.badge("In merge queue", "info") end
	if pr.mergeStateStatus == "BEHIND" then return U.badge("Branch behind", "warning") end
	if pr.reviewDecision == "CHANGES_REQUESTED" then return U.badge("Changes requested", "warning") end
	if pr.reviewDecision == "REVIEW_REQUIRED" then return U.badge("Review required", "warning") end
	if checks == "running" then return U.badge("Checks running", "warning", "clock-circle") end
	if pr.mergeStateStatus == "BLOCKED" then
		if pr.isMergeQueueEnabled then return U.badge("Merge queue required", "warning") end
		if Github.adminMergeAvailable(pr) then
			return Badge.Badge {
				"Merge available on GitHub", size = "md", tone = "info",
				tooltip = "GitHub’s API reports a block. Your account can merge as an admin. Check the requirements on GitHub.",
			}
		end
		return U.badge("Merge blocked by GitHub", "warning")
	end
	if pr.mergeStateStatus == "CLEAN" then return U.badge("Ready to merge", "success", "check-circle") end
	return U.badge("Merge status unknown")
end

return function(s)
	local pr = s.pr
	local body = Github.trim(U.visible(pr.body))
	return U.scroll(ui.column {
		w_full = true, items = "center",
		ui.column { max_w = 980, w_full = true, p = if s.narrow then "$space.3" else "$space.6", gap = "$space.4",
			U.title(pr.title),
			U.row(status(pr), U.person(pr.author), U.mono(pr.headRefName), U.icon("arrow-right"), U.mono(pr.baseRefName)),
			U.line(),
			if body == "" then U.hint("No description provided.") else U.md(body),
		},
	}, "pr-overview", s.overviewOffset)
end
