local TextField = require("@ds/text_field")
local Tabs = require("@ds/tabs")
local Select = require("@ds/select")
local Badge = require("@ds/badge")
local Github = require("./github")
local U = require("./ui")

local filters = {
	{ label = "Needs my review", value = "review-requested:@me" },
	{ label = "Mine", value = "author:@me" },
	{ label = "Involved", value = "involves:@me" },
}

local function row(s, pr, i)
	local repo = pr.repository.nameWithOwner
	local rollup = Github.rollup(pr)
	local name = U.author(pr.author)
	local open = function() s.open(Github.parse(pr.url)) end
	local title = U.row(
		U.ell(pr.title, true),
		if not s.narrow then U.stat(pr) else nil
	)
	local meta = U.row(
		Badge.PullRequest { state = if pr.isDraft then "draft" else "open", number = pr.number },
		U.ell(`{repo}  ·  {name}`),
		if not s.narrow and pr.reviewDecision == "APPROVED" then U.badge("Approved", "success") else nil,
		if rollup then U.checkBadge(rollup) else nil,
		if not s.tiny then U.hint(U.age(pr.updatedAt), "tertiary") else nil
	)
	return U.item("pr-" .. i, `{repo} #{pr.number} {pr.title}`, false, open, ui.column {
		w_full = true, py = "$space.1", gap = "$space.2",
		title, meta,
	})
end

return function(s)
	local function filter()
		s.loadInbox(false)
	end
	local function submit()
		local text = Github.trim(s.search:peek())
		if string.match(text, "^[%w_.%-]+/[%w_.%-]+$") and not string.find("/" .. text .. "/", "/%.%.?/") then
			s.filter:set("repo:" .. text)
			filter()
		else
			s.open(Github.parse(text))
		end
	end
	local options = table.clone(filters)
	if string.sub(s.filter:get(), 1, 5) == "repo:" then
		table.insert(options, { label = string.sub(s.filter:get(), 6), value = s.filter:get() })
	end
	local list = {}
	for i, pr in s.inbox do
		if i > 1 then table.insert(list, U.line()) end
		table.insert(list, row(s, pr, i))
	end
	if s.inboxError then
		table.insert(list, U.empty("Could not open pull requests", s.inboxError, U.button("Retry", filter)))
	elseif s.inboxBusy then
		table.insert(list, U.loading("Reading GitHub"))
	elseif #s.inbox == 0 then
		table.insert(list, U.empty("No open pull requests here", "Choose a different filter or paste a pull request link."))
	elseif s.cursor then
		table.insert(list, U.pad(U.button("Load more", function() s.loadInbox(true) end, "secondary", "load-more"), true))
	end
	local function refresh() s.loadInbox(false, true) end
	local recent = Github.parse(s.storage.recent:get() or "")
	local function resume() s.open(recent, false, true) end
	return ui.column {
		w_full = true, h_full = true, items = "center", gap = "$space.3",
		ui.column {
			w_full = true, max_w = 1020, px = if s.narrow then "$space.3" else "$space.6",
			pt = if s.narrow then "$space.3" else "$space.5", gap = "$space.4", shrink = 0,
			U.row(U.title("Pull Requests"), if s.total then U.badge(tostring(s.total)) else nil, U.space(), U.action("refresh", "Refresh pull requests", refresh, "refresh-list", s.inboxBusy)),
			ui.row {
				w_full = true, gap = "$space.2", items = "center",
				TextField { value = s.search, placeholder = if s.tiny then "PR link or owner/repo" else "Paste a PR link, owner/repo#123 or owner/repo", name = "Open pull request", size = "sm", grow = 1, clearable = true, on_commit = submit },
				U.button("Open", submit, "secondary", "open-pr", function() return Github.trim(s.search:get()) == "" end),
			},
			if recent then U.row(U.icon("magic-stick"), U.ell(`{recent.repo} #{recent.number}`, true),
				U.button("Resume review", resume, "secondary", "resume-review")) else nil,
			if s.tiny or #options > 3 then Select { value = s.filter, options = options, size = "sm", name = "Pull request filter", on_change = filter, w_full = true }
			else Tabs { value = s.filter, options = options, size = "sm", label = "Pull request filter", on_change = filter },
		},
		U.scroll(ui.column {
			w_full = true, items = "center", pb = "$space.4",
			ui.column {
				w_full = true, max_w = 1020, px = if s.narrow then "$space.2" else "$space.6",
				ui.column { w_full = true, border = 1, border_color = "$border.subtle", rounded = "$radius.lg", overflow = "hidden", table.unpack(list) },
			},
		}, "requests", s.inboxOffset),
	}
end
