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
	if pr.mergeStateStatus == "BLOCKED" or pr.mergeStateStatus == "BEHIND" or pr.reviewDecision == "CHANGES_REQUESTED"
		or pr.reviewDecision == "REVIEW_REQUIRED" then return U.badge("Blocked", "warning") end
	if checks == "running" then return U.badge("Checks running", "warning", "clock-circle") end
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
