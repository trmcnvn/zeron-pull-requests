local Git = require("@ds/git")
local FileTree = require("@ds/file_tree")
local Checkbox = require("@ds/checkbox")
local U = require("./ui")
local Review = require("./review")
local Threads = require("./threads")

local function model(index)
	if index.model then return index.model end
	local tree = FileTree.model("Changed files")
	local function folder(path)
		if not path then return 0 end
		if tree.by_path[path] then return tree.by_path[path] end
		local parent, name = string.match(path, "^(.+)/([^/]+)$")
		return FileTree.add(tree, folder(parent), name or path, true)
	end
	for _, file in index.files do
		local parent, name = string.match(file.filename, "^(.+)/([^/]+)$")
		local status = if file.status == "removed" then "deleted" elseif file.status == "copied" then "added" else file.status
		FileTree.add(tree, folder(parent), name or file.filename, false, status)
	end
	index.model = FileTree.finish(tree)
	return index.model
end

local function tree(s, file)
	local pr = s.pr
	local function open(path)
		s.treeOpen = false
		s.jump(path)
	end
	local reveal = ui.use_state(if s.revealFile then file.filename else nil)
	if s.revealFile then
		ui.effect(function() s.revealFile = reveal:get() ~= nil end)
	end
	local seen = 0
	for _ in s.viewed do seen += 1 end
	return ui.column {
		w = if not s.narrow then U.railWidth else nil, w_full = s.narrow, h_full = true, shrink = 0,
		border_sides = { 0, 1, 0, 0 }, border_color = "$border.subtle",
		U.pad(U.row(U.label("Files"), U.space(), U.hint(`{seen} of {pr.changedFiles} viewed`),
			U.action("alt-arrow-left", "Hide file tree", function() s.treeHidden, s.treeOpen = true, false s.refresh() end, "hide-tree")), true),
		FileTree {
			id = "changed-files", w_full = true, grow = 1, min_h = 0, basis = 0, model = model(pr.index),
			active = ui.use_state(file.filename), filter = s.filterFiles, offset = s.fileOffset, folds = s.folders,
			reveal = reveal, on_open = open,
		},
		if pr.index.cursor then U.pad(U.more(s, "paths", `Load more files · {#s.files} of {pr.changedFiles}`, function() s.api.paths(pr) end), true) else nil,
	}
end

local function toolbar(s, file, showTree, split)
	local pr = s.pr
	local path = file.filename
	local function move(by)
		local target = s.files[s.file + by]
		if target then s.jump(target.filename)
		elseif by == 1 and pr.index.cursor then
			local n = s.file + 1
			s.request("paths", function()
				s.api.paths(pr)
				if s.pr == pr and s.section == "Code" and s.file + 1 == n and s.files[n] then s.jump(s.files[n].filename) end
			end)
		end
	end
	local function toggleView(value)
		s.viewed[path] = if value then true else nil
		s.viewVersion += 1
		s.storage.viewed(s.ref.url):set({ head = pr.headRefOid, base = pr.baseRefOid, files = s.viewed, version = s.viewVersion })
		s.refresh()
	end
	local function openFile()
		s.zeron.open_url(file.blob_url or (pr.url .. "/files"))
	end
	local function show()
		s.treeHidden, s.treeOpen, s.revealFile = false, true, true
		s.refresh()
	end
	local function toggleSplit()
		s.split = not s.split
		s.refresh()
	end
	local function raw()
		s.raw = not s.raw
		s.refresh()
	end
	return ui.column {
		w_full = true, gap = "$space.1", p = "$space.3", shrink = 0,
		U.row(
			if not showTree then U.action("folder-with-files", "Show file tree", show, "show-tree") else nil,
			U.ell(path, true),
			if #s.drafts > 0 then U.button(`Pending · {#s.drafts}`, function() s.go("Review") end, "secondary", "pending-review") else nil,
			U.action("alt-arrow-left", "Previous file", function() move(-1) end, "previous-file", s.file <= 1),
			U.action("alt-arrow-right", "Next file", function() move(1) end, "next-file", s.file >= #s.files and not pr.index.cursor),
			U.action("arrow-up-right", "Open file on GitHub", openFile, "file-external")
		),
		if file.additions then U.row(
			if file.status ~= "modified" then U.badge(file.status) else nil, U.stat(file), U.space(),
			Checkbox { name = "Mark file viewed", label = "Viewed", value = function() return s.viewed[path] == true end, on_change = toggleView },
			if not s.narrow and not s.raw then U.button(if split then "Unified" else "Split", toggleSplit, "secondary", "split-diff") else nil,
			if file.patch and file.patch ~= "" then U.action(if s.raw then "file-diff" else "document", if s.raw then "Show highlighted diff" else "Select patch text", raw, "patch-text") else nil
		) else nil,
		if file.previous_filename then U.hint("Renamed from " .. file.previous_filename) else nil,
		if s.raw then U.row(U.label("Patch text"), U.space(), U.button("Back to diff", raw, "secondary", "back-diff")) else nil,
		if s.requests.paths and not showTree then U.wait(s, "paths", "Reading file names", function() s.api.paths(pr) end) else nil,
	}
end

local function editor(s, file)
	local drawer = s.drawer
	if not drawer then return nil end
	local function close()
		s.drawer = nil
		s.refresh()
	end
	if drawer.draft then return Review.editor(s, file, drawer, close) end
	for _, t in s.pr.threads do
		if drawer.thread == t.id then
			return U.col(
				U.row(U.label(Threads.location(t)), U.space(),
					U.button("Comments", function() s.discuss(t) end, "ghost", "all-comments"),
					U.action("close", "Close thread", close, "close-thread")),
				Threads.discussion(s, t, true)
			)
		end
	end
	return nil
end

local function diff(s, file, split)
	if s.raw and file.patch then return U.scroll(U.pad(U.mono(file.patch, "primary"), true), "plain-patch") end
	local lines = s.lines(file)
	if #lines == 0 then
		return U.empty("No text diff available", "GitHub omits the patch for some binary, large or renamed files.",
			U.button("Open changes on GitHub", function() s.zeron.open_url(s.pr.url .. "/files") end))
	end
	local runs = Git.highlight(lines, file.filename) or {}
	if split and not file.pairs then file.pairs = Git.pairs(lines) end
	local pairs = if split then file.pairs else nil
	local anchor = s.anchor(file, s.line, s.side)
	local first = s.drawer and s.anchor(file, s.drawer.start_line, s.drawer.start_side) or anchor
	local marks = {}
	local function attach(index, item)
		if not index then return end
		marks[index] = marks[index] or {}
		table.insert(marks[index], item)
	end
	for _, t in s.pr.threads do
		if t.path == file.filename and not t.isOutdated then attach(s.anchor(file, t.line, t.diffSide), { thread = t }) end
	end
	for i, draft in s.drafts do
		if draft.path == file.filename then attach(s.anchor(file, draft.line, draft.side), { draft = i }) end
	end
	local selection = ui.use_state(nil)
	local function choose(a, b)
		local lo, hi = math.min(a, b), math.max(a, b)
		for i = lo, hi do
			if lines[i].kind == "hunk" then
				s.zeron.toast("Choose lines in the same diff hunk.")
				return
			end
		end
		local start, finish = lines[lo], lines[hi]
		local drawer = { draft = 0 }
		if lo < hi then
			drawer.start_line, drawer.start_side = start.new or start.old, if start.new then "RIGHT" else "LEFT"
		end
		s.line, s.side = finish.new or finish.old, if finish.new then "RIGHT" else "LEFT"
		for _, mark in marks[hi] or {} do
			local existing = s.drafts[mark.draft]
			if existing and existing.start_line == drawer.start_line and existing.start_side == drawer.start_side then drawer.draft = mark.draft break end
		end
		s.drawer, s.revealLine = drawer, true
		selection:set(nil)
		s.refresh()
	end
	local function line(n, left)
		local l = lines[n]
		local side = if l.new then "RIGHT" else "LEFT"
		local id = `{side}-{l.new or l.old}`
		local interactive = not left or side == "LEFT"
		local function mark()
			local span = selection:get()
			if span and n >= math.min(span.start, span.finish) and n <= math.max(span.start, span.finish) then return "lit" end
			if first and anchor and n >= first and n <= anchor then return "lit" end
			return if marks[n] then "present" else nil
		end
		local function click(e)
			local span = selection:peek()
			if e and e.shift and span then choose(span.start, n)
			else selection:set({ start = n, finish = n }) end
		end
		local function edit()
			local span = selection:peek()
			choose(if span and span.finish == n then span.start else n, n)
		end
		if not interactive then l = { kind = " ", old = l.old, text = l.text } end
		return Git.DiffLine {
			line = l, narrow = s.narrow or split, wrap = true, runs = runs[n], mark = mark,
			on_comment = if interactive then edit else nil,
			slot = {
				id = "add-" .. id,
				on_drag = function()
					selection:set({ start = n, finish = n })
					return { source = "pr-review", path = file.filename, at = n }
				end,
				drag_preview = function() return ui.div { w = 1, h = 1 } end,
				on_drag_end = function() selection:set(nil) end,
			},
			row = if interactive then {
				id = "line-" .. id, on_click = click,
				drop_when = function(p) return type(p) == "table" and p.source == "pr-review" and p.path == file.filename and lines[p.at] ~= nil end,
				on_drag_over = function(p) selection:set({ start = p.at, finish = n }) end,
				on_drop = function(p) choose(p.at, n) end,
			} else nil,
		}
	end
	local showEditor = if s.revealLine and s.drawer and s.drawer.draft then U.showEditor() else nil
	local function after(rows, index)
		if not index then return end
		for _, item in marks[index] or {} do
			local t = item.thread
			local draft = s.drafts[item.draft]
			local function show()
				if t then s.jump(t.path, t.line, t.diffSide, { thread = t.id, start_line = t.startLine, start_side = t.startDiffSide })
				else s.jump(draft.path, draft.line, draft.side, { draft = item.draft, start_line = draft.start_line, start_side = draft.start_side }) end
			end
			local active = s.drawer and ((t and s.drawer.thread == t.id) or (item.draft and s.drawer.draft == item.draft))
			if active then continue end
			local name = if t then U.author(t.first.author) else "Your draft"
			local count = t and t.comments.totalCount or 0
			table.insert(rows, U.item(if t then "link-" .. t.id else "draft-" .. item.draft, name, false, show,
				U.row(U.icon(if t then "chat-round-line" else "pen"),
					U.badge(if not t then "Draft" elseif t.isResolved then "Resolved" else "Open", if not t then "neutral" elseif t.isResolved then "success" else "warning"),
					U.ell(if t then `{name} · {count} {if count == 1 then "comment" else "comments"}` else string.gsub(draft.body, "%s+", " ")),
					U.icon("alt-arrow-down"))))
		end
		if anchor == index and s.drawer then
			local view = editor(s, file)
			if view then
				table.insert(rows, ui.column { w_full = true, p = "$space.3", on_resize = showEditor, view })
			end
		end
	end
	local function half(n, left)
		return ui.column { grow = 1, min_w = 0, basis = 0, bg = if n then nil else "$surface.raised", if n then line(n, left) else nil }
	end
	local function row(i)
		local pair = pairs and pairs[i]
		local hunk = if pair then pair.hunk elseif lines[i].kind == "hunk" then lines[i] else nil
		if hunk then return Git.hunk_row(hunk) end
		local rows = {}
		if pair then
			table.insert(rows, ui.row { w_full = true, items = "stretch", half(pair.li, true),
				ui.div { w = 1, shrink = 0, bg = "$border.subtle" }, half(pair.ri, false) })
			if pair.li ~= pair.ri then after(rows, pair.li) end
			after(rows, pair.ri)
		else
			table.insert(rows, line(i))
			after(rows, i)
		end
		return if #rows == 1 then rows[1] else ui.column { w_full = true, table.unpack(rows) }
	end
	local list = ui.ref()
	if anchor and s.revealLine then
		local top, target = first, anchor
		for i, pair in pairs or {} do
			if pair.li == first or pair.ri == first then top = i end
			if pair.li == anchor or pair.ri == anchor then target = i break end
		end
		local row = math.max(1, target - 8, math.min(top - 1, target - 3))
		ui.after(0, function()
			local el = list:peek()
			if el then
				el:scroll_to_row(row, { align = "start" })
				s.revealLine = false
			end
		end)
	end
	return ui.column { w_full = true, grow = 1, basis = 0, min_h = 0,
		if s.line and not anchor then U.pad(U.hint("The selected line is outside this patch."), true) else nil,
		if s.drawer and not anchor then editor(s, file) else nil,
		ui.list { id = "diff", ref = list, w_full = true, grow = 1, basis = 0, min_h = 0, offset = s.diffOffset,
			count = if pairs then #pairs else #lines, measured = true, height = 26, overscan = 4, ahead = 0, row = row },
	}
end

return function(s)
	local pr = s.pr
	local index = pr.index
	if #s.files == 0 and not index.complete then
		return U.wait(s, "paths", "Reading changed files", function() s.api.paths(pr, not s.requests.anchors) end)
	end
	if not pr.threadsReady then s.request("anchors", function() s.api.threads(pr) end) end
	if s.target and not index.byPath[s.target] and not index.complete then
		local path = s.target
		return U.wait(s, "locate-" .. path, "Locating changed file", function() s.api.locate(pr, path) end)
	end
	if s.target then
		local n = index.byPath[s.target]
		s.target = nil
		if not n then return U.empty("This file is outside the current diff.", nil, U.button("First file", function() s.file = 1 s.refresh() end)) end
		s.file = n
	end
	local n = s.file
	local item = s.files[n]
	if not item then return U.empty("No changes", "This pull request has no changed files.") end
	local file = item.detail
	local showTree = if s.narrow then s.treeOpen == true else not s.treeHidden
	local side = if showTree then tree(s, item) else nil
	if s.narrow and showTree then return side end
	local split = s.split and not s.narrow and not s.raw
	return ui.row { w_full = true, grow = 1, basis = 0, min_h = 0,
		side,
		ui.column { grow = 1, basis = 0, min_w = 0, h_full = true,
			toolbar(s, file or item, showTree, split), U.line(),
			if type(s.requests.anchors) == "string" then U.wait(s, "anchors", "Reading conversations", function() s.api.threads(pr) end) else nil,
			if pr.moreThreads then U.more(s, "anchors", "Load more comment locations", function() s.api.threads(pr) end) else nil,
			if file then diff(s, file, split) else U.wait(s, "patch-" .. n, "Reading file diff", function() s.api.patch(pr, n) end),
		},
	}
end
