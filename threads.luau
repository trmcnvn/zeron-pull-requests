local Git = require("@ds/git")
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
		s.refresh()
	end
	local function send()
		local body = Github.trim(field:peek())
		if body == "" or not canReply(s, thread) then return end
		local ref = s.ref
		s.write(function()
			if thread then s.api.reply(thread.id, body) else s.api.comment(ref, body) end
		end, function()
			s.replyTo[id], s.buffers[key] = nil, nil
			s.zeron.toast(if thread then "Reply posted on GitHub" else "Comment posted on GitHub")
		end)
	end
	local show = s.revealReply == id
	if show then s.revealReply = nil end
	return ui.column {
		w_full = true, gap = "$space.3", shrink = 0, on_resize = if show then U.showEditor() else nil,
		if target then U.hint("Reply to @" .. target) else nil,
		U.note(field, if thread then "Write a reply" else "Add a comment", 3),
		U.row(if thread or target then U.button("Cancel", cancel, "ghost", "cancel-reply", s.busy) else nil,
			U.space(), U.button(if thread then "Reply on GitHub" else "Comment on GitHub", send, "accent", "post-comment", function()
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
		if not thread then s.commentsOffset:set(0) end
		s.refresh()
	end
	local view = U.col(
		U.row(U.person(item.author),
			if to then U.hint("replied to @" .. to) else nil,
			if item.state then U.badge(decisions[item.state] or item.state) else nil,
			U.hint(U.age(item.submittedAt or item.createdAt), "tertiary"), U.space(),
			if body ~= "" and canReply(s, thread) then U.button("Quote reply", quote, "ghost", "quote-" .. item.id) else nil,
			if item.url then U.action("arrow-up-right", "Open comment on GitHub", function() s.zeron.open_url(item.url) end, "open-" .. item.id) else nil),
		if body ~= "" then U.md(body) elseif not item.state then U.hint("No visible text.") else nil
	)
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
	local queue, pr = s.pendingThreads, s.pr
	queue[t.id] = t
	ui.on_cleanup(function() queue[t.id] = nil end)
	return U.wait(s, "conversations", "Reading conversation", function()
		ui.sleep(20):await()
		if s.pr ~= pr then return end
		local targets = {}
		for id, thread in queue do
			if not thread.loaded or (s.section == "Comments" and thread.diffHunk == nil) then table.insert(targets, thread) end
			queue[id] = nil
		end
		if #targets > 0 then s.api.conversations(targets, nil, s.section == "Code") end
	end)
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
		s.refresh()
	end
	local canResolve = if t.isResolved then t.viewerCanUnresolve else t.viewerCanResolve
	local rows = {}
	if not compact then table.insert(rows, if t.diffHunk == nil then loading(s, t) else context(t)) end
	for i, item in t.comments.nodes do table.insert(rows, post(s, t, item, i)) end
	if t.more then
		table.insert(rows, U.more(s, "replies-" .. t.id, "Show more replies", function() s.api.conversations({ t }, t.more) end))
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

local function thread(s, t)
	local folded = s.folded[t.id]
	if folded == nil then folded = t.isResolved or t.isOutdated end
	local function toggle()
		s.folded[t.id] = not folded
		s.refresh()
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
					if t.line and t.originalLine and (t.line ~= t.originalLine or t.startLine ~= t.originalStartLine) then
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

local function entry(s, item)
	return ui.column { w_full = true, items = "center",
		ui.column { w_full = true, max_w = 980, px = if s.narrow then "$space.2" else "$space.5", pt = "$space.3", item } }
end

local function general(s)
	local pr = s.pr
	if not pr.events then return U.wait(s, "discussion", "Reading discussion", function() s.api.discussion(pr) end) end
	local more = pr.moreComments or pr.moreReviews
	local composeRow = if Github.canComment(pr) then 1 else 0
	if composeRow == 0 and #pr.events == 0 and not more then return U.empty("No discussion yet") end
	return ui.list {
		id = "discussion", grow = 1, min_h = 0, basis = 0, w_full = true, offset = s.commentsOffset,
		measured = true, count = #pr.events + composeRow + (if more then 1 else 0), height = 170, overscan = 1, ahead = 0,
		row = function(i)
			if i == composeRow then return entry(s, compose(s)) end
			local item = pr.events[i - composeRow]
			if not item then return entry(s, U.more(s, "discussion", "Older activity", function() s.api.discussion(pr) end)) end
			return entry(s, U.col(U.line(), post(s, nil, item, i)))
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
			if s.revealThread == t.id then at = #visible s.folded[t.id] = false end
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
		id = "conversations", ref = list, grow = 1, min_h = 0, basis = 0, w_full = true, offset = s.commentsOffset,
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
		{ label = "Discussion", value = "general", count = if pr.commentCount > 0 then pr.commentCount else nil },
		{ label = "All threads", value = "All" }, { label = "Open", value = "Open" },
		{ label = "Resolved", value = "Resolved" }, { label = "Outdated", value = "Outdated" },
	}
	local selected = ui.use_state(if s.thread == "general" then "general" else s.filterThreads)
	local function choose(key)
		s.commentsOffset:set(0)
		s.thread, s.filterThreads = if key == "general" then key else nil, if key == "general" then "All" else key
		s.refresh()
	end
	return ui.column {
		w_full = true, grow = 1, min_h = 0, basis = 0,
		U.pad(U.row(
			if pr.threadCount == 0 then U.label("Discussion")
			elseif s.narrow then Select { name = "Comment filter", value = selected, options = options, on_change = choose, size = "sm", w = 142 }
			else Tabs { value = selected, options = options, label = "Comment filter", look = "pill", size = "sm", on_change = choose },
			U.space(), U.button(if #s.drafts > 0 then `Pending · {#s.drafts}` else "Drafts", function() s.go("Review") end, "secondary", "pending-review")
		), true), U.line(),
		if s.thread == "general" then general(s) else conversations(s),
	}
end

return M
