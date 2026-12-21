local Git = require("@ds/git")
local Select = require("@ds/select")
local Text = require("@ds/text")
local Github = require("./github")
local U = require("./ui")

local M = {}

local function composer(s, thread)
	local key = if thread then "reply-" .. thread.id else "comment"
	local field = U.field(s, key)
	local function send()
		local body = Github.trim(field:peek())
		if body == "" then return end
		local ref = s.ref
		s.write(function()
			if thread then s.api.reply(thread.id, body) else s.api.comment(ref, body) end
		end, function()
			s.buffers[key] = nil
			s.zeron.toast(if thread then "Reply posted on GitHub" else "Comment posted on GitHub")
		end)
	end
	return U.col(
		U.note(field, if thread then "Write a reply" else "Add a comment", 3),
		U.row(U.space(), U.button(if thread then "Reply on GitHub" else "Comment on GitHub", send, "accent", "post-comment", function()
			return s.busy:get() or Github.trim(field:get()) == ""
		end))
	)
end

function M.location(t)
	local n = t.line or t.originalLine
	return t.path .. (if n then `:{n}` else "")
end

local function context(t)
	local first = t.comments.nodes[1]
	if not first or not first.diffHunk or first.diffHunk == "" then return nil end
	local lines = Git.parse(first.diffHunk)
	local runs = Git.highlight(lines, t.path) or {}
	local rows = {}
	for i = math.max(1, #lines - 4), #lines do
		local l = lines[i]
		if l.kind ~= "hunk" then
			table.insert(rows, Git.DiffLine { line = l, narrow = true, wrap = true, runs = runs[i] })
		end
	end
	return ui.column { w_full = true, rounded = "$radius.md", overflow = "hidden", bg = "$surface.raised", table.unpack(rows) }
end

function M.discussion(s, t, compact)
	local first = t.comments.nodes[1]
	local function resolve()
		s.write(function() s.api.resolve(t.id, not t.isResolved) end, function()
			s.zeron.toast(if t.isResolved then "Thread reopened" else "Thread resolved")
		end)
	end
	local function jump()
		s.jump(t.path, if t.isOutdated then nil else t.line, t.diffSide, { thread = t.id })
	end
	local canResolve = if t.isResolved then t.viewerCanUnresolve else t.viewerCanResolve
	local rows = {
		U.row(
			U.badge(if t.isResolved then "Resolved" else "Open", if t.isResolved then "success" else "warning"),
			if t.isOutdated then U.badge("Outdated") else nil,
			U.space(),
			if canResolve then U.button(if t.isResolved then "Reopen on GitHub" else "Resolve on GitHub", resolve, "secondary", "resolve-thread", s.busy) else nil,
			if first and first.url then U.action("arrow-up-right", "Open thread on GitHub", function() s.zeron.open_url(first.url) end, "open-thread") else nil
		),
	}
	if not compact then
		table.insert(rows, U.row(U.mono(M.location(t)), U.space(), if not s.filesLoaded or s.fileFor(t.path) then U.button(if t.isOutdated then "Current file" else "Show in code", jump, "secondary", "thread-code") else nil))
		local snippet = context(t)
		if snippet then table.insert(rows, snippet) end
	end
	for i, post in t.comments.nodes do
		if i > 1 then table.insert(rows, U.line()) end
		table.insert(rows, U.post(post))
	end
	if t.comments.totalCount > #t.comments.nodes then
		table.insert(rows, U.hint(`Showing the first {#t.comments.nodes} replies. Open the thread on GitHub to see all {t.comments.totalCount}.`))
	end
	table.insert(rows, composer(s, t))
	return ui.column { w_full = true, gap = "$space.4", table.unpack(rows) }
end

local function general(s)
	local events = table.clone(s.pr.comments.nodes)
	for _, event in s.pr.reviews.nodes do
		if event.submittedAt and (event.body ~= "" or event.state ~= "COMMENTED") then table.insert(events, event) end
	end
	table.sort(events, function(a, b) return (a.submittedAt or a.createdAt) > (b.submittedAt or b.createdAt) end)
	local rows = { U.label("Pull request discussion"), composer(s) }
	local c, r = s.pr.comments, s.pr.reviews
	if c.totalCount > #c.nodes or r.totalCount > #r.nodes then
		table.insert(rows, U.hint("Showing the latest 60 comments and reviews. Older activity is available on GitHub."))
	end
	if #events == 0 then table.insert(rows, U.hint("No general comments or reviews yet.")) end
	local states = { APPROVED = "Approved", CHANGES_REQUESTED = "Changes requested", DISMISSED = "Dismissed", COMMENTED = "Reviewed" }
	for _, event in events do
		table.insert(rows, U.line())
		table.insert(rows, U.row(U.person(event.author), if event.state then U.badge(states[event.state] or event.state) else nil,
			U.hint(U.age(event.submittedAt or event.createdAt)), U.space(),
			U.action("arrow-up-right", "Open on GitHub", function() s.zeron.open_url(event.url) end)))
		if event.body and event.body ~= "" then table.insert(rows, U.md(event.body)) end
	end
	return ui.column { w_full = true, gap = "$space.3", table.unpack(rows) }
end

function M.view(s)
	local counts = { All = #s.pr.threads, Open = s.openThreads(), Outdated = 0 }
	counts.Resolved = counts.All - counts.Open
	local options, visible, found = {}, {}, nil
	for _, t in s.pr.threads do
		if t.isOutdated then counts.Outdated += 1 end
		if s.filterThreads == "All" or (s.filterThreads == "Open" and not t.isResolved)
			or (s.filterThreads == "Resolved" and t.isResolved) or (s.filterThreads == "Outdated" and t.isOutdated) then
			if s.thread == t.id then found = t end
			table.insert(visible, t)
			local first = t.comments.nodes[1]
			table.insert(options, { label = U.author(first and first.author) .. " · " .. M.location(t), value = t.id })
		end
	end
	if s.thread ~= "general" then found = found or visible[1] end
	s.thread = if found then found.id elseif s.thread == "general" or counts.All == 0 then "general" else nil
	local function choose(id)
		s.thread = id
		s.refresh()
	end
	local scopes = {}
	for _, key in { "All", "Open", "Resolved", "Outdated" } do
		table.insert(scopes, { value = key, label = `{key} · {counts[key]}` })
	end
	local scope = Select {
		value = ui.use_state(s.filterThreads), name = "Thread filter", options = scopes, w = 146, size = "sm",
		on_change = function(key) s.filterThreads, s.thread = key, nil s.refresh() end,
	}
	local bar = U.pad(U.row(scope, U.space(), U.button("Discussion", function() choose("general") end, if s.thread == "general" then "secondary" else "ghost", "pr-discussion")), true)
	local detail = if found then M.discussion(s, found, false) elseif s.thread == "general" then general(s)
		else U.empty("No matching threads", "Select another filter to see more.")
	if s.narrow then
		table.insert(options, { value = "general", label = "Pull request discussion" })
		return ui.column { w_full = true, grow = 1, basis = 0, min_h = 0, bar, U.line(),
			U.scroll(U.pad(U.col(Select { name = "Thread", options = options, value = ui.use_state(s.thread), on_change = choose, size = "sm", w_full = true }, detail), true), "thread-detail") }
	end
	local rows = {}
	for i, t in visible do
		local first = t.comments.nodes[1] or {}
		local excerpt = string.gsub(string.gsub(first.body or "", "^>%s*", ""), "%s+", " ")
		table.insert(rows, U.item("thread-" .. i, M.location(t), s.thread == t.id, function() choose(t.id) end,
			ui.column { w_full = true, gap = "$space.2",
				U.row(U.ell(U.author(first.author), true), U.hint(U.age(first.createdAt)), U.badge(tostring(t.comments.totalCount))),
				Text { excerpt, w_full = true, truncate = true },
				Text { string.match(M.location(t), "[^/]+$"), style = "mono", w_full = true, tone = "secondary", truncate = true },
				U.row(if t.isOutdated then U.badge("Outdated") else nil, if t.isResolved then U.badge("Resolved", "success") else U.badge("Open", "warning")),
			}))
	end
	if #rows == 0 then table.insert(rows, U.empty("No matching threads")) end
	return ui.row {
		w_full = true, grow = 1, min_h = 0, basis = 0,
		ui.column { w = if s.wide then 316 else 270, shrink = 0, h_full = true, bg = "$surface.raised",
			bar, U.line(), U.scroll(ui.column { w_full = true, pb = "$space.4", table.unpack(rows) }, "threads") },
		ui.column { min_w = 0, grow = 1, basis = 0, U.scroll(U.pad(detail), "thread-detail") },
	}
end

return M
