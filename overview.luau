local Badge = require("@ds/badge")
local Github = require("./github")
local U = require("./ui")

local function checks(s)
	local total, required, blocking, first = #s.pr.checks, 0, 0, 1
	local passed, failed, running, skipped = 0, 0, 0, 0
	for index, check in s.pr.checks do
		local outcome = Github.status(check)
		if outcome == "passed" then passed += 1 end
		if outcome == "failed" then failed += 1 end
		if outcome == "running" then running += 1 end
		if outcome == "skipped" then skipped += 1 end
		if check.isRequired then
			required += 1
			if outcome == "failed" or outcome == "running" then
				if blocking == 0 then first = index end
				blocking += 1
			end
		end
	end
	local count = s.openThreads()
	local info = if total == 0 then "No checks reported" else `{passed} passed · {failed} failed · {running} running`
	if skipped > 0 then info ..= ` · {skipped} skipped` end
	local decision = ({ APPROVED = "Approved", CHANGES_REQUESTED = "Changes requested", REVIEW_REQUIRED = "Review required" })[s.pr.reviewDecision]
	local merge = s.pr.mergeStateStatus
	local merged = s.pr.state == "MERGED"
	local state = if merged then "Merged" elseif s.pr.state == "CLOSED" then "Closed" elseif s.pr.isDraft then "Draft"
		elseif merge == "CLEAN" then "Ready to merge" elseif merge == "DIRTY" then "Merge conflicts"
		elseif merge == "BLOCKED" then "Merge blocked" elseif merge == "BEHIND" then "Branch out of date"
		elseif merge == "UNSTABLE" then "Checks incomplete" else "Merge status unknown"
	return U.card(
		U.row(U.label(state), U.space(), if decision and s.pr.state == "OPEN" then U.badge(decision, if decision == "Approved" then "success" else "warning") else nil),
		U.line(),
		U.row(U.label("Checks"), U.space(), U.button("Inspect checks", function() s.checkAt(first) end, "ghost", "inspect-checks")),
		U.hint(info),
		if required > 0 then U.hint(`{blocking} of {required} required checks outstanding`, if blocking > 0 then "danger" else "secondary") else nil,
		U.line(),
		U.row(U.hint(`{count} open {if count == 1 then "thread" else "threads"}`), U.space(), U.button("Comments", function()
			s.filterThreads, s.thread = if count > 0 then "Open" else "All", nil
			s.go("Comments")
		end, "ghost", "open-threads"))
	)
end

local function files(s)
	local rows = {}
	for i, f in s.files do
		if i > 80 then break end
		local function open() s.jump(f.filename) end
		table.insert(rows, U.item("change-" .. i, f.filename, false, open,
			ui.row { w_full = true, gap = "$space.2", items = "center",
				U.icon("file-diff"), U.ell(f.filename, true), U.stat(f) }))
	end
	local more = s.pr.changedFiles - #rows
	return U.col(
		U.row(U.label("Changed files"), U.badge(tostring(s.pr.changedFiles)), U.space(), U.button("Review code", function() s.go("Code") end, "ghost", "go-code")),
		if s.fileError then U.hint(s.fileError, "danger") else ui.column { w_full = true, gap = "$space.1", table.unpack(rows) },
		if more > 0 and not s.fileError then U.hint(`{more} more files. Open Code for the full list.`) else nil
	)
end

return function(s)
	local pr = s.pr
	local body = Github.trim(string.gsub(pr.body or "", "<!%-%-.-%-%->", ""))
	local headline = U.col(
		U.row(Badge.PullRequest { state = if pr.isDraft then "draft" else string.lower(pr.state), number = pr.number, size = "md" }, U.title(pr.title)),
		U.row(U.person(pr.author), U.mono(pr.headRefName), U.icon("arrow-right"), U.mono(pr.baseRefName), U.stat(pr))
	)
	local changes = U.col(
		U.label("Description"),
		if body == "" then U.hint("No description provided.") else U.md(string.sub(body, 1, 16000)),
		if #body > 16000 then U.button("Full description on GitHub", function() s.zeron.open_url(pr.url) end, "ghost") else nil,
		U.line(), files(s)
	)
	local layout
	if s.wide then
		layout = ui.row {
			w_full = true, gap = "$space.6", items = "start",
			ui.column { grow = 1, basis = 0, min_w = 0, changes },
			ui.column { w = 326, shrink = 0, checks(s) },
		}
	else
		layout = U.col(checks(s), changes)
	end
	return U.scroll(ui.column {
		w_full = true, items = "center",
		ui.column { max_w = 1240, w_full = true, p = if s.narrow then "$space.3" else "$space.6", gap = "$space.5", headline, layout },
	}, "pr-overview")
end
