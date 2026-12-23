local Git = require("@ds/git")
local Button = require("@ds/button")
local Look = require("@ds/look")
local People = require("@ds/people")
local Select = require("@ds/select")
local Tabs = require("@ds/tabs")
local Github = require("./github")
local U = require("./ui")

local M = {}

local function range(start, line)
	return if start and start ~= line then `{start}–{line}` else tostring(line)
end

function M.location(t)
	local line = t.line or t.originalLine
	local span = range(if t.line then t.startLine else t.originalStartLine, line)
	return t.path .. (if line then ":" .. span else "") .. (if t.diffSide == "LEFT" then " (old)" else "")
end

local function canReply(s, thread)
	return Github.canComment(s.pr) and (not thread or thread.viewerCanReply)
end

local function compose(s, thread)
	local id = if thread then thread.id else "general"
	local key = "reply-" .. id
	local target = s.replyTo[id]
	local field = U.field(s, key)
	local function cancel()
		s.replyTo[id], s.buffers[key] = nil, nil
		if thread then s.refreshThreads() else s.refresh() end
	end
	local function send()
		local body = Github.trim(field:peek())
		if body == "" or not canReply(s, thread) then return end
		local ref = s.ref
		s.write(function()
			if thread then s.api.reply(thread.id, body) else s.api.comment(ref, body) end
		end, function()
			s.replyTo[id], s.buffers[key] = nil, nil
			if not thread then s.activityTarget = "latest" end
			s.zeron.toast(if thread then "Reply posted on GitHub" else "Comment posted on GitHub")
		end)
	end
	local show = s.revealReply == id
	if show then s.revealReply = nil end
	return ui.column {
		w_full = true, gap = "$space.3", shrink = 0, on_resize = if show then U.showEditor() else nil,
		if target then U.hint("Reply to @" .. target) else nil,
		U.note(field, if thread then "Write a reply" else "Add a comment", 3),
		U.row(if thread or target then U.button("Cancel", cancel, "ghost", if thread then "cancel-" .. key else "cancel-reply", s.busy) else nil,
			U.space(), U.button(if thread then "Reply on GitHub" else "Comment on GitHub", send, "accent", if thread then "post-" .. key else "post-comment", function()
				return s.busy:get() or s.loading or Github.trim(field:get()) == ""
			end))
	}
end

local decisions = { APPROVED = "Approved", CHANGES_REQUESTED = "Changes requested", DISMISSED = "Dismissed", COMMENTED = "Reviewed" }

local function commentBody(text)
	local body = U.visible(text)
	if not string.match(body, "^%s*<") then return body end
	local lower = string.lower(body)
	local start = string.match(lower, "^%s*<details%f[%s>][^>]*>%s*()")
	local first, last, rest = string.match(lower, "^%s*<summary%f[%s>][^>]*>().-()</summary%s*>()", start or 1)
	if not start and not first then return body end
	local finish = start and string.find(lower, "</details%s*>%s*$")
	local content = Github.trim(string.sub(body, rest or start, if finish then finish - 1 else -1))
	if not first then return content end
	local summary = string.sub(body, first, last - 1)
	summary = string.gsub(summary, "</?(%a+)%f[%s/>][^>]*>", function(tag)
		local name = string.lower(tag)
		if name == "strong" or name == "b" then return "**" end
		if name == "em" or name == "i" then return "*" end
		if name == "code" then return "`" end
		return if name == "br" then " " else ""
	end)
	summary = string.gsub(Github.trim(summary), "%s+", " ")
	if summary == "" then return content end
	return if content == "" then summary else summary .. "\n\n" .. content
end

local function timestamp(iso)
	local at = U.date(iso)
	if not at then return nil end
	local format = if os.date("%Y", at) == os.date("%Y") then "%b %d, %H:%M" else "%b %d, %Y, %H:%M"
	return ui.text {
		os.date(format, at), text_size = "$font.size.sm", color = "$text.secondary", tabular = true,
		tooltip = os.date("%d %b %Y, %H:%M:%S %Z", at), shrink = 0,
	}
end

local function revision(s, commit)
	local sha = commit.abbreviatedOid
	local label = `Open commit {sha} on GitHub`
	return Button {
		tone = "ghost", size = "xs", label = label, tooltip = label,
		on_click = function() s.zeron.open_url(commit.url) end,
		ui.text { sha, font = "$font.mono", text_size = "$font.size.sm", color = Look.accented_ink("$text.primary") },
	}
end

local function post(s, thread, item, i)
	local name = U.author(item.author)
	local body = commentBody(item.body)
	local to = item.replyTo and U.author(item.replyTo.author)
	local function quote()
		local id = if thread then thread.id else "general"
		local key = "reply-" .. id
		local excerpt = string.match(body, "^%s*([^\r\n]+)") or ""
		if #excerpt > 0 then
			local text = s.buffers[key] or ""
			s.buffers[key] = text .. (if text ~= "" then "\n\n" else "") .. "> " .. excerpt .. "\n\n"
		end
		s.replyTo[id], s.revealReply = name, id
		if thread then
			s.refreshThreads()
		else
			s.activityTarget = "latest"
			s.refresh()
		end
	end
	local commit = item.commit or item.afterCommit or (item.pullRequestReview and item.pullRequestReview.commit)
	local tone = if item.state == "APPROVED" then "success" elseif item.state == "CHANGES_REQUESTED" then "danger" else "neutral"
	local actions = ui.row {
		items = "center", gap = "$space.1", shrink = 0,
		if body ~= "" and canReply(s, thread) then
			if s.narrow then U.action("chat-round-line", "Quote reply", quote, "quote-" .. item.id)
			else U.button("Quote reply", quote, "ghost", "quote-" .. item.id) else nil,
		if item.url then U.action("arrow-up-right", if item.state then "Open review on GitHub" else "Open comment on GitHub", function() s.zeron.open_url(item.url) end, "open-" .. item.id) else nil,
	}
	local details = ui.row {
		items = "center", gap = "$space.2", flex_wrap = true,
		timestamp(item.submittedAt or item.createdAt),
		if commit then ui.row { items = "center", shrink = 0,
			U.hint(if item.afterCommit then "after" else "on"), revision(s, commit) } else nil,
	}
	local view = ui.column {
		w_full = true, gap = "$space.2",
		ui.row {
			w_full = true, gap = "$space.2", items = "start",
			ui.column {
				grow = 1, basis = 0, min_w = 0, gap = "$space.1",
				ui.row {
					w_full = true, gap = "$space.2", items = "center", min_h = 24, flex_wrap = true,
					if thread then U.person(item.author) else U.label(name),
					if to then U.hint("replied to @" .. to) else nil,
					if item.state then U.badge(decisions[item.state] or item.state, tone) else nil,
					if not s.narrow then details else nil,
				},
				if s.narrow then details else nil,
			},
			actions,
		},
		if body ~= "" then U.md(body) elseif not item.state then U.hint("No visible text.") else nil,
	}
	if thread and i > 1 then
		return ui.column { w_full = true, pl = if s.narrow then "$space.3" else "$space.5", border_sides = { 0, 0, 0, 2 }, border_color = "$border.subtle", view }
	end
	return view
end

local function context(t)
	if not t.diffHunk or t.diffHunk == "" then return nil end
	if not t.context then
		local lines = Git.parse(t.diffHunk)
		local runs = Git.highlight(lines, t.path) or {}
		t.context = {}
		local last = t.originalLine or t.line
		local start = t.originalStartLine or last
		for i = math.max(1, #lines - 4), #lines do
			local line = lines[i]
			if line.kind == "hunk" then continue end
			local n = if t.diffSide == "LEFT" then line.old else line.new
			local selected = n and last and n >= start and n <= last
			table.insert(t.context, { line = line, narrow = true, wrap = true, runs = runs[i],
				mark = if selected then function() return "lit" end else nil })
		end
	end
	local rows = {}
	for _, row in t.context do table.insert(rows, Git.DiffLine(row)) end
	return ui.column { w_full = true, rounded = "$radius.md", overflow = "hidden", bg = "$surface.raised", table.unpack(rows) }
end

local function loading(s, t)
	local queue, pr, row = s.pendingThreads, s.pr, {}
	queue[row] = t
	ui.on_cleanup(function() queue[row] = nil end)
	return U.wait(s, "conversations", "Reading conversation", function()
		ui.sleep(20):await()
		if s.pr ~= pr then return end
		local targets = {}
		for key, thread in queue do
			if not thread.loaded or (s.section == "Activity" and thread.diffHunk == nil) then table.insert(targets, thread) end
			queue[key] = nil
		end
		if #targets > 0 then s.api.conversations(targets, nil, s.section == "Code") end
	end, s.refreshThreads)
end

function M.discussion(s, t, compact)
	if not t.loaded then return ui.column { w_full = true, min_h = 200, loading(s, t) } end
	local function resolve()
		s.write(function() s.api.resolve(t.id, not t.isResolved) end, function()
			s.zeron.toast(if t.isResolved then "Thread reopened" else "Thread resolved")
		end)
	end
	local function reply()
		s.replyTo[t.id], s.revealReply = U.author(t.first.author), t.id
		s.refreshThreads()
	end
	local canResolve = if t.isResolved then t.viewerCanUnresolve else t.viewerCanResolve
	local rows = {}
	if not compact then table.insert(rows, if t.diffHunk == nil then loading(s, t) else context(t)) end
	for i, item in t.comments.nodes do table.insert(rows, post(s, t, item, i)) end
	if t.more then
		table.insert(rows, U.more(s, "replies-" .. t.id, "Show more replies", function() s.api.conversations({ t }, t.more) end, s.refreshThreads))
	end
	local allowed = canReply(s, t)
	if allowed and s.replyTo[t.id] then table.insert(rows, compose(s, t)) end
	table.insert(rows, U.row(
		if allowed and not s.replyTo[t.id] then U.button("Reply", reply, "secondary", "reply-" .. t.id) else nil,
		U.space(),
		if canResolve then U.button(if t.isResolved then "Reopen on GitHub" else "Resolve on GitHub", resolve, "ghost", "resolve-" .. t.id, s.busy) else nil
	))
	return ui.column { w_full = true, gap = "$space.3", table.unpack(rows) }
end

local function threadCard(s, t, timeline)
	local folded = s.folded[t.id]
	if folded == nil then folded = not timeline and (t.isResolved or t.isOutdated) end
	local function toggle()
		s.folded[t.id] = not folded
		s.refreshThreads()
	end
	local function jump()
		local drawer = { thread = t.id, start_line = t.startLine, start_side = t.startDiffSide }
		s.jump(t.path, if t.isOutdated then nil else t.line, t.diffSide, drawer)
	end
	return ui.column {
		w_full = true, border = 1, border_color = "$border.subtle", rounded = "$radius.lg", overflow = "hidden",
		ui.row {
			w_full = true, items = "center", px = "$space.3", py = "$space.2", gap = "$space.2", bg = "$surface.raised",
			U.action(if folded then "alt-arrow-right" else "alt-arrow-down", if folded then "Expand conversation" else "Collapse conversation", toggle, "fold-" .. t.id),
			ui.column { grow = 1, basis = 0, min_w = 0, gap = "$space.1", on_click = toggle,
				U.mono(M.location(t), "primary"),
				U.row(
					U.badge(if t.isResolved then "Resolved" else "Open", if t.isResolved then "success" else "warning"),
					if t.isOutdated then U.badge("Outdated") else nil,
					if folded then U.hint(U.author(t.first.author)) else nil,
					U.hint(`{t.comments.totalCount} {if t.comments.totalCount == 1 then "comment" else "comments"}`),
					if t.line and t.originalLine and (t.line ~= t.originalLine or (t.startLine or t.line) ~= (t.originalStartLine or t.originalLine)) then
						U.hint((if t.originalStartLine then "Originally on lines " else "Originally on line ") .. range(t.originalStartLine, t.originalLine))
					else nil
				)
			},
			if not s.narrow then U.button(if t.isOutdated then "Current file" else "Show in code", jump, "ghost", "code-" .. t.id)
			else U.action("file-code", "Show in code", jump, "code-" .. t.id),
		},
		if not folded then U.pad(M.discussion(s, t, false), s.narrow) else nil,
	}
end

local function thread(s, t, timeline)
	return ui.presence(s.threadTick, function() return threadCard(s, t, timeline) end, { w_full = true })
end

local function entry(s, item)
	return ui.column { w_full = true, items = "center",
		ui.column { w_full = true, max_w = 980, px = if s.narrow then "$space.2" else "$space.5", pt = "$space.3", item } }
end

local function event(s, item, first, last)
	local lead, body
	if item.first then
		lead = Git.glyph("chat-round-line", nil, 24)
		body = thread(s, item, true)
	elseif item.__typename == "PullRequestCommit" then
		local commit = item.commit
		local author = commit.author or {}
		local name = if author.user then author.user.login else author.name or "Unknown author"
		lead = Git.glyph("git-commit", nil, 24)
		body = ui.column {
			w_full = true, gap = "$space.1",
			U.row(U.label(name), U.hint("committed"), revision(s, commit), U.space(), timestamp(commit.committedDate)),
			U.hint(commit.messageHeadline),
		}
	elseif item.__typename == "HeadRefForcePushedEvent" then
		lead = Git.glyph("git-branch", nil, 24)
		local changes = ui.row {
			items = "center", shrink = 0,
			if item.beforeCommit then revision(s, item.beforeCommit) else nil,
			if item.beforeCommit and item.afterCommit then U.icon("arrow-right") else nil,
			if item.afterCommit then revision(s, item.afterCommit) else nil,
		}
		body = U.row(U.label(U.author(item.actor)), U.hint("force-pushed"), changes, U.space(), timestamp(item.createdAt))
	else
		local name = U.author(item.author)
		lead = People.face({ id = name, name = name }, 24)
		body = if item.state and item.body == "" then post(s, nil, item) else ui.column {
			w_full = true, p = "$space.3", rounded = "$radius.lg", bg = "$surface.raised",
			border = 1, border_color = "$border.subtle", post(s, nil, item),
		}
	end
	return ui.column {
		w_full = true, items = "center",
		ui.column {
			w_full = true, max_w = 980, px = if s.narrow then "$space.2" else "$space.5",
			ui.row {
				w_full = true, relative = true, gap = "$space.3", items = "start", py = "$space.2",
				ui.div {
					absolute = true, left = 11.5, top = if first then 20 else 0, bottom = if last then nil else 0,
					h = if last then (if first then 0 else 20) else nil, w = 1, bg = "$border.strong", pointer_events = "none",
				},
				lead, ui.column { grow = 1, basis = 0, min_w = 0, body },
			},
		},
	}
end

local function timelineRows(pr)
	local reviews, groups, rows = {}, {}, {}
	for i, item in pr.events do
		if item.__typename == "PullRequestReview" then reviews[item.id] = i end
	end
	for _, t in pr.threads do
		local review = t.first.pullRequestReview
		if review and not review.submittedAt then continue end
		local index = review and reviews[review.id]
		if not index then
			if review and pr.moreActivity then continue end
			local at = if review then review.submittedAt else t.first.createdAt or ""
			index = 0
			for i = #pr.events, 1, -1 do
				local item = pr.events[i]
				local time = item.submittedAt or item.createdAt or (item.commit and item.commit.committedDate)
				if time and time <= at then index = i break end
			end
			if index == 0 and pr.moreActivity then continue end
		end
		groups[index] = groups[index] or {}
		table.insert(groups[index], t)
	end
	local oldest = pr.threads[1] and pr.threads[1].first.pullRequestReview
	local unplaced = pr.moreThreads and not pr.moreActivity
	for i = 0, #pr.events do
		local item, group = pr.events[i], groups[i]
		if item then
			table.insert(rows, item)
			if pr.moreThreads and item.comments and item.comments.totalCount > (if group then #group else 0)
				and (not oldest or not oldest.submittedAt or item.submittedAt <= oldest.submittedAt) then
				table.insert(rows, { moreThreads = true })
				unplaced = false
			end
		end
		if group then table.move(group, 1, #group, #rows + 1, rows) end
	end
	if unplaced then table.insert(rows, 1, { moreThreads = true }) end
	return rows
end

local function timeline(s)
	local pr = s.pr
	if not pr.events then return U.wait(s, "activity", "Reading activity", function() s.api.activity(pr) end) end
	local events = timelineRows(pr)
	local earlier = if pr.moreActivity then 1 else 0
	local extra = earlier + (if Github.canComment(pr) then 1 else 0)
	local count = extra + #events
	if count == 0 then return U.empty("No activity yet") end
	local list = ui.ref()
	local positions, listTick = {}, ui.use_state(0)
	for i, item in pr.events do positions[item] = i end
	local function refreshRows()
		if not list:peek() then s.refresh() return end
		events = timelineRows(pr)
		listTick:set(listTick:peek() + 1)
	end
	local target = s.activityTarget or (if s.activityAtEnd:peek() then "latest" else nil)
	if target then
		local row = count
		if type(target) == "number" then
			row = target
		elseif target ~= "latest" then
			for i, item in events do
				if item.url and string.match(item.url, "#.*$") == target then row = i + earlier break end
			end
		end
		ui.after(0, function()
			local el = list:peek()
			if el then
				el:scroll_to_row(row, { align = if target == "latest" or type(target) == "number" then "end" else "start" })
				s.activityTarget = nil
			end
		end)
	end
	local function loadEarlier()
		local previous = pr.events
		s.api.activity(pr)
		if s.pr == pr and pr.events ~= previous then
			s.activityTarget = math.max(1, #timelineRows(pr) - #events + (if pr.moreActivity then 1 else 0))
		end
	end
	return ui.list {
		id = "timeline", ref = list, grow = 1, min_h = 0, basis = 0, w_full = true, offset = s.activityOffset,
		measured = true, follow = target == "latest", at_end = s.activityAtEnd, height = 160, overscan = 0, ahead = 0,
		count = function() listTick:get() return extra + #events end,
		key = function(i)
			local version = listTick:get()
			local item = events[i - earlier]
			if not item then return if i == earlier then "earlier" else "composer" end
			return item.id or positions[item] or `load-{i}-{version}`
		end,
		row = function(_, index)
			local i = index:peek()
			if i == earlier then return entry(s, U.more(s, "activity", "Load earlier activity", loadEarlier)) end
			local n = i - earlier
			local item = events[n]
			if not item then return entry(s, ui.column { w_full = true, pb = "$space.3", compose(s) }) end
			if item.moreThreads then
				local visible = true
				ui.on_cleanup(function() visible = false end)
				return entry(s, U.wait(s, "anchors", "Reading conversations", function()
					ui.sleep(20):await()
					if visible then s.api.threads(pr, true) end
				end, refreshRows))
			end
			return event(s, item, n == 1, n == #events)
		end,
	}
end

local function conversations(s)
	local pr = s.pr
	if not pr.threadsReady and s.requests.paths == true then return U.loading("Reading conversations") end
	if not pr.threadsReady then return U.wait(s, "anchors", "Reading conversations", function() s.api.threads(pr) end) end
	local visible, at = {}, nil
	for _, t in pr.threads do
		if s.linkComment and string.match(t.first.url or "", "#discussion_r(%d+)$") == s.linkComment then
			s.revealThread, s.linkComment = t.id, nil
		end
		local scope = s.filterThreads
		if scope == "All" or (scope == "Open" and not t.isResolved) or (scope == "Resolved" and t.isResolved) or (scope == "Outdated" and t.isOutdated) then
			table.insert(visible, t)
		end
	end
	table.sort(visible, function(a, b)
		if a.isResolved ~= b.isResolved then return not a.isResolved end
		if a.isOutdated ~= b.isOutdated then return not a.isOutdated end
		return (a.first.createdAt or "") > (b.first.createdAt or "")
	end)
	if s.revealThread then
		for i, t in visible do
			if s.revealThread == t.id then at = i s.folded[t.id] = false break end
		end
	end
	local list = ui.ref()
	if at then
		ui.after(0, function()
			local el = list:peek()
			if el then el:scroll_to_row(at, { align = "start" }) s.revealThread = nil end
		end)
	end
	if #visible == 0 and not pr.moreThreads then return U.empty("No matching conversations") end
	return ui.list {
		id = "conversations", ref = list, grow = 1, min_h = 0, basis = 0, w_full = true, offset = s.activityOffset,
		measured = true, count = #visible + (if pr.moreThreads then 1 else 0), height = 320, overscan = 0, ahead = 0,
		row = function(i)
			local t = visible[i]
			if t then return entry(s, thread(s, t)) end
			return entry(s, U.more(s, "anchors", "More conversations", function() s.api.threads(pr) end))
		end,
	}
end

function M.view(s)
	local pr = s.pr
	if pr.threadCount == 0 then s.thread = "general" end
	local options = {
		{ label = "Timeline", value = "general" },
		{ label = "All threads", value = "All", count = pr.threadCount }, { label = "Open", value = "Open" },
		{ label = "Resolved", value = "Resolved" }, { label = "Outdated", value = "Outdated" },
	}
	local selected = ui.use_state(if s.thread == "general" then "general" else s.filterThreads)
	local function choose(key)
		s.activityOffset:set(0)
		if key == "general" then s.activityTarget = "latest" end
		s.thread, s.filterThreads = if key == "general" then key else nil, if key == "general" then "All" else key
		s.refresh()
	end
	return ui.column {
		w_full = true, grow = 1, min_h = 0, basis = 0,
		U.pad(U.row(
			if pr.threadCount == 0 then U.label("Timeline")
			elseif s.narrow then Select { name = "Activity filter", value = selected, options = options, on_change = choose, size = "sm", w = 142 }
			else Tabs { value = selected, options = options, label = "Activity filter", look = "pill", size = "sm", on_change = choose },
			U.space(), U.button(if #s.drafts > 0 then `Pending · {#s.drafts}` else "Drafts", function() s.go("Review") end, "secondary", "pending-review")
		), true), U.line(),
		if s.thread == "general" then timeline(s) else conversations(s),
	}
end

return M
