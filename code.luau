local Git = require("@ds/git")
local Select = require("@ds/select")
local Checkbox = require("@ds/checkbox")
local Text = require("@ds/text")
local U = require("./ui")
local Review = require("./review")
local Threads = require("./threads")

local function files(s)
	local rows, folder, count, threads = {}, nil, 0, {}
	for _, t in s.pr.threads do
		if not t.isResolved then threads[t.path] = (threads[t.path] or 0) + 1 end
	end
	for i, file in s.files do
		local path = file.filename
		local parent = string.match(path, "^(.+)/") or ""
		if parent ~= folder then
			folder = parent
			if folder ~= "" then
				table.insert(rows, ui.row { w_full = true, px = "$space.3", pt = "$space.3", pb = "$space.1", gap = "$space.2",
					U.icon("folder"), U.ell(folder) })
			end
		end
		local seen = s.viewed[path]
		if seen then count += 1 end
		table.insert(rows, U.item("file-" .. i, path, s.file == i, function() s.jump(path) end,
			ui.column { w_full = true, gap = "$space.1",
				ui.row { w_full = true, gap = "$space.2", items = "center",
					if seen then U.icon("check-circle", "$zeron.diff.added") else U.icon("file-code"), U.ell(string.match(path, "[^/]+$"), true) },
				ui.row { w_full = true, pl = "$space.5", gap = "$space.2", items = "center",
					U.stat(file), if threads[path] then U.badge(tostring(threads[path]), "warning", "chat-round-line") else nil },
			}))
	end
	return ui.column { w = 252, h_full = true, shrink = 0, bg = "$surface.raised",
		U.pad(U.row(U.label("Files"), U.space(), U.hint(`{count} of {#s.files} viewed`)), true), U.line(),
		U.scroll(ui.column { w_full = true, pb = "$space.4", table.unpack(rows) }, "files", s.fileOffset) }
end

local function picker(s)
	local options = {}
	for i, file in s.files do
		table.insert(options, { value = i, label = file.filename, icon = if s.viewed[file.filename] then "check-circle" else "file-code" })
	end
	return Select {
		name = "Changed file", value = ui.use_state(s.file), options = options, w_full = true, size = "sm",
		on_change = function(i) s.jump(s.files[i].filename) end,
	}
end

local function toolbar(s, file, tree, total, split)
	local path = file.filename
	local function move(by)
		local target = s.files[s.file + by]
		if target then s.jump(target.filename) end
	end
	local function page(by)
		s.chunk += by
		s.drawer, s.line = nil, nil
		s.diffOffset:set(0)
		s.refresh()
	end
	local function toggleView(value)
		s.viewed[path] = if value then true else nil
		s.viewVersion += 1
		s.storage.viewed(s.ref.url):set({ head = s.pr.headRefOid, base = s.pr.baseRefOid, files = s.viewed, version = s.viewVersion })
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
	local function openFile()
		s.zeron.open_url(file.blob_url or (s.pr.url .. "/files"))
	end
	local status = if file.status == "modified" then nil else U.badge(file.status)
	local controls = U.row(
		if tree then U.ell(path, true) else nil, status, U.stat(file),
		if not tree then U.space() else nil,
		Checkbox { name = "Mark file viewed", label = "Viewed", value = function() return s.viewed[path] == true end, on_change = toggleView },
		if not s.narrow and not s.raw then U.button(if split then "Unified" else "Split", toggleSplit, "secondary", "split-diff") else nil,
		if file.patch and file.patch ~= "" then U.action(if s.raw then "file-diff" else "document", if s.raw then "Show highlighted diff" else "Select patch text", raw, "patch-text") else nil,
		U.action("alt-arrow-left", "Previous file", function() move(-1) end, "previous-file", s.file <= 1),
		U.action("alt-arrow-right", "Next file", function() move(1) end, "next-file", s.file >= #s.files),
		U.action("arrow-up-right", "Open file on GitHub", openFile, "file-external")
	)
	return ui.column { w_full = true, shrink = 0, gap = "$space.2", p = "$space.3",
		if not tree then picker(s) else nil,
		controls,
		if file.previous_filename then U.hint("Renamed from " .. file.previous_filename) else nil,
		if s.raw then U.row(U.label("Patch text"), U.space(), U.button("Back to diff", raw, "secondary", "back-diff"))
		elseif total > 1 then U.row(U.hint(`Part {s.chunk + 1} of {total}`), U.space(),
			U.action("alt-arrow-up", "Previous part", function() page(-1) end, "prev-part", s.chunk == 0),
			U.action("alt-arrow-down", "Next part", function() page(1) end, "next-part", s.chunk + 1 >= total)) else nil,
		if #s.files < s.pr.changedFiles then U.hint(`GitHub returned {#s.files} of {s.pr.changedFiles} files.`, "warning") else nil,
	}
end

local function inspector(s, file)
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
				U.row(U.label(if t.isOutdated then "Original thread" elseif t.line then `Line {t.line}` else "File comment"), U.space(),
					U.button("Comments", function() s.discuss(t) end, "ghost", "all-comments"),
					U.action("close", "Close thread", close, "close-thread")),
				if t.isOutdated then U.hint("This comment refers to an earlier revision.") else nil,
				Threads.discussion(s, t, true)
			)
		end
	end
	return nil
end

local function diff(s, file, split, drawer)
	if s.raw and file.patch then
		return U.scroll(U.pad(U.mono(file.patch, "primary"), true), "plain-patch")
	end
	local lines = s.lines(file)
	local runs = Git.highlight(lines, file.filename) or {}
	local from = s.chunk * s.partSize
	local part = {}
	for n = from + 1, math.min(from + s.partSize, #lines) do table.insert(part, lines[n]) end
	local anchor = s.anchor(file, s.line, s.side)
	local frame
	local focused = false
	local function reveal(_, el)
		ui.after(0, function()
			if not focused and el.y and frame and frame.y and frame.height then
				focused = true
				local y = s.diffOffset:peek() + el.y - frame.y - math.min(128, frame.height * 0.25)
				s.diffOffset:set(math.max(0, y))
			end
		end)
	end
	local marks, drafts = {}, {}
	local function attach(index, item)
		if not index then return end
		marks[index] = marks[index] or {}
		table.insert(marks[index], item)
	end
	for _, t in s.pr.threads do
		if t.path == file.filename and not t.isOutdated then
			attach(s.anchor(file, t.line, t.diffSide), { thread = t })
		end
	end
	for i, draft in s.drafts do
		if draft.path == file.filename then
			local idx = s.anchor(file, draft.line, draft.side)
			if idx then drafts[idx] = i end
			attach(idx, { draft = i })
		end
	end
	local function line(index, left)
		local n = index + from
		local l = lines[n]
		local side = if l.new then "RIGHT" else "LEFT"
		local at = l.new or l.old
		local edit = function()
			s.line, s.side, s.drawer = at, side, { draft = drafts[n] or 0 }
			s.refresh()
		end
		local mark = if anchor == n then "lit" elseif marks[n] then "present" else nil
		if left and l.new then l = { kind = " ", old = l.old, text = l.text } end
		local interactive = not left or side == "LEFT"
		local id = `{side}-{at}`
		return Git.DiffLine {
			line = l, narrow = s.narrow or split, wrap = true, runs = runs[n],
			mark = if mark then function() return mark end else nil,
			on_comment = if interactive then edit else nil, slot = { id = "add-" .. id },
			row = { id = if interactive then "line-" .. id else nil, on_resize = if anchor == n and interactive then reveal else nil },
		}
	end
	local rows = {}
	local function after(n)
		if not n then return end
		local index = n + from
		for _, item in marks[index] or {} do
			local t = item.thread
			local first = if t then t.comments.nodes[1] else s.drafts[item.draft]
			if not first then continue end
			local function show()
				if t then s.jump(t.path, t.line, t.diffSide, { thread = t.id })
				else s.jump(first.path, first.line, first.side, { draft = item.draft }) end
			end
			local active = s.drawer and ((t and s.drawer.thread == t.id) or (item.draft and s.drawer.draft == item.draft))
			local title = if t then U.author(first.author) else "Your draft"
			table.insert(rows, U.item(if t then "link-" .. t.id else "draft-" .. item.draft, title, active == true, show,
				ui.row { w_full = true, gap = "$space.2", items = "center",
					U.icon(if t then "chat-round-line" else "pen"),
					U.badge(if not t then "Draft" elseif t.isResolved then "Resolved" else "Open", if not t then "neutral" elseif t.isResolved then "success" else "warning"),
					if not s.narrow and t then U.label(title) else nil,
					U.ell((string.gsub(first.body or "", "%s+", " "))), U.icon("alt-arrow-right") }))
		end
		if anchor == index and drawer and not s.wide then table.insert(rows, U.pad(drawer, true)) end
	end
	local function half(n, left)
		return ui.column { grow = 1, min_w = 0, basis = 0, bg = if n then nil else "$surface.raised", if n then line(n, left) else nil }
	end
	if drawer and not s.wide and not anchor then table.insert(rows, U.pad(drawer, true)) end
	if s.line and not anchor then table.insert(rows, U.pad(U.hint("The selected line is outside the patch supplied by GitHub."), true)) end
	if #lines == 0 then
		table.insert(rows, U.empty("No text diff available", "GitHub omits the patch for some binary, large or renamed files.",
			U.button("Open changes on GitHub", function() s.zeron.open_url(s.pr.url .. "/files") end)))
	elseif split then
		for _, pair in Git.pairs(part) do
			if pair.hunk then table.insert(rows, Git.hunk_row(pair.hunk))
			else
				table.insert(rows, ui.row { w_full = true, items = "stretch", half(pair.li, true),
					ui.div { w = 1, shrink = 0, bg = "$border.subtle" }, half(pair.ri, false) })
				if pair.li ~= pair.ri then after(pair.li) end
				after(pair.ri)
			end
		end
	else
		for n, l in part do
			table.insert(rows, if l.kind == "hunk" then Git.hunk_row(l) else line(n))
			after(n)
		end
	end
	return ui.scroll { id = "diff", on_resize = function(_, el) frame = el end, grow = 1, min_h = 0, w_full = true, basis = 0, offset = s.diffOffset,
		ui.column { w_full = true, shrink = 0, pb = "$space.4", table.unpack(rows) } }
end

return function(s)
	if s.fileError then return U.empty("Could not load files", s.fileError, U.button("Retry", function() s.open(s.ref, true) end)) end
	local file = s.files[s.file]
	if not file then return U.empty("No changes", "This pull request has no changed files.") end
	local total = math.max(1, math.ceil(#s.lines(file) / s.partSize))
	s.chunk = math.min(s.chunk, total - 1)
	local split = s.split and not s.narrow and not s.raw
	local drawer = if s.raw then nil else inspector(s, file)
	local tree = s.wide and (not drawer or s.large) and (not split or (s.large and not drawer))
	return ui.row { w_full = true, grow = 1, basis = 0, min_h = 0,
		if tree then files(s) else nil,
		ui.column { grow = 1, basis = 0, min_w = 0,
			toolbar(s, file, tree, total, split), U.line(), diff(s, file, split, drawer) },
		if drawer and s.wide then ui.column { w = if s.large then 358 else 312, shrink = 0, h_full = true, bg = "$surface.raised",
			U.scroll(U.pad(drawer, true), "inspector") } else nil,
	}
end
