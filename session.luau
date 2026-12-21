local Github = require("./github")
local Git = require("@ds/git")

local M = {}

function M.new(zeron, api, storage, props)
	local resume = if not props.tab then storage.sidebar else nil
	local s = {
		zeron = zeron, api = api, storage = storage, tab = props.tab,
		tick = ui.use_state(0), width = ui.use_state(0),
		search = ui.use_state(resume and resume.search or ""), filter = ui.use_state(resume and resume.filter or "review-requested:@me"),
		inbox = {}, history = resume and resume.history or {}, busy = ui.use_state(false), buffers = {},
		inboxOffset = ui.use_state(resume and resume.inboxOffset or 0), overviewOffset = ui.use_state(0),
		activityOffset = ui.use_state(0), activityAtEnd = ui.use_state(false),
		threadTick = ui.use_state(0),
		checksOffset = ui.use_state(0), stepOffset = ui.use_state(0),
		section = "Overview", split = false, filterThreads = "All", checkScope = "All",
	}
	local request = 0
	local active = true
	local remembered = {
		"section", "file", "thread", "filterThreads", "checkScope", "split", "raw", "line", "side",
		"drawer", "verdict", "agentPage", "destination", "target", "treeHidden", "folded", "expandedSteps",
		"replyTo", "model", "effort", "catalog", "revealFile", "revealThread", "linkComment", "activityTarget", "checkRun",
	}
	local offsets = { "overviewOffset", "diffOffset", "fileOffset", "activityOffset", "checksOffset", "stepOffset" }
	ui.on_cleanup(function()
		active = false
		if props.tab then return end
		local page = {
			ref = s.ref, history = s.history, search = s.search:peek(), filter = s.filter:peek(), inboxOffset = s.inboxOffset:peek(),
			inbox = s.inbox, cursor = s.cursor, total = s.total, inboxExpiry = s.inboxExpiry,
		}
		if s.pr then
			page.head, page.base = s.pr.headRefOid, s.pr.baseRefOid
			page.check = s.checkId
			page.path = s.files[s.file] and s.files[s.file].filename
			page.folders, page.filterFiles = s.folders:peek(), s.filterFiles:peek()
			for _, key in remembered do page[key] = s[key] end
			if s.activityAtEnd:peek() then page.activityTarget = "latest" end
			for _, key in offsets do page[key] = s[key]:peek() end
		end
		storage.sidebar = page
	end)

	function s.refresh()
		if active then s.tick:set(s.tick:peek() + 1) end
	end

	function s.refreshThreads()
		if s.section == "Activity" then s.threadTick:set(s.threadTick:peek() + 1) else s.refresh() end
	end

	function s.go(section)
		if section ~= "Code" and s.drawer and s.drawer.draft then s.drawer = nil end
		s.section = section
		s.preview = false
		s.editDraft = nil
		s.refresh()
	end

	function s.loadInbox(more, force)
		request += 1
		local token, filter = request, s.filter:peek()
		s.inboxError = nil
		s.inboxBusy = true
		local after = if more then s.cursor else nil
		if not more and not force then
			s.inbox, s.cursor, s.total, s.inboxExpiry = {}, nil, nil, nil
			s.inboxOffset:set(0)
		end
		s.refresh()
		ui.task(function()
			local ok, data = pcall(api.inbox, filter, after, force)
			if not active or request ~= token then return end
			s.inboxBusy = false
			if ok then
				if not more then s.inbox = {} end
				local known = {}
				for _, pr in s.inbox do known[pr.url] = true end
				for _, pr in data.items do
					if pr.url and not known[pr.url] then table.insert(s.inbox, pr) end
				end
				s.cursor, s.total = data.cursor, data.total
				if not more then s.inboxExpiry = data.expires end
			else
				s.inboxError = Github.reason(data)
			end
			s.refresh()
		end)
	end

	function s.back()
		request += 1
		s.ref, s.pr, s.message, s.loading = nil, nil, nil, false
		if not s.inboxExpiry or s.inboxBusy then s.loadInbox(false)
		elseif s.inboxExpiry <= os.time() then s.loadInbox(false, true)
		else s.refresh() end
	end

	function s.request(key, load, refresh)
		if s.loading or s.requests[key] then return end
		local pr, requests = s.pr, s.requests
		requests[key] = true
		ui.task(function()
			local ok, why = pcall(load)
			if not active or requests ~= s.requests or pr ~= s.pr then return end
			requests[key] = if ok then nil else Github.reason(why)
			if refresh then refresh() else s.refresh() end
		end)
	end

	function s.fileFor(path)
		return s.pr.index.byPath[path]
	end

	function s.lines(file)
		if not file then return {} end
		if not file.lines then
			file.lines = if file.patch and file.patch ~= "" then Git.parse(file.patch) else {}
			file.left, file.right = {}, {}
			for i, line in file.lines do
				if line.old then file.left[line.old] = i end
				if line.new then file.right[line.new] = i end
			end
		end
		return file.lines
	end

	function s.anchor(file, line, side)
		if not file or not line then return nil end
		s.lines(file)
		return if side == "LEFT" then file.left[line] else file.right[line]
	end

	function s.jump(path, line, side, drawer)
		local n = s.fileFor(path)
		if not n and s.pr.index.complete then
			zeron.toast("This file is outside the changed files.")
			return
		end
		s.target = if not n then path else nil
		s.diffOffset:set(0)
		s.raw, s.revealLine, s.revealFile = false, line ~= nil, true
		s.file, s.line, s.side, s.drawer = n or 1, line, side or "RIGHT", drawer
		s.go("Code")
	end

	function s.discuss(t)
		s.thread, s.filterThreads, s.revealThread = t.id, "All", t.id
		s.folded[t.id] = false
		s.activityOffset:set(0)
		s.go("Activity")
	end

	function s.saveDrafts()
		s.draftVersion += 1
		s.savedSummary = s.summary:peek()
		storage.drafts(s.ref.url):set({
			head = s.pr.headRefOid, base = s.pr.baseRefOid, version = s.draftVersion,
			entries = s.drafts, summary = s.savedSummary, older = s.older,
		})
	end

	s.diffOffset = ui.use_state(0)
	s.fileOffset = ui.use_state(0)
	s.folders = ui.use_state({})
	s.filterFiles = ui.use_state("")
	s.summary = ui.use_state("")
	local function current(saved, pr)
		return saved and saved.head == pr.headRefOid and saved.base == pr.baseRefOid
	end

	local function readDrafts(pr, saved)
		s.draftVersion = saved and saved.version or 0
		s.drafts, s.older = {}, saved and saved.older
		s.savedSummary = ""
		if current(saved, pr) then
			for _, entry in saved.entries or {} do table.insert(s.drafts, table.clone(entry)) end
			s.savedSummary = saved.summary or ""
		elseif saved and (#(saved.entries or {}) > 0 or (saved.summary or "") ~= "") then
			s.older = { head = saved.head, base = saved.base, entries = saved.entries, summary = saved.summary }
		end
		s.summary:set(s.savedSummary)
	end

	local function readViewed(pr, seen)
		s.viewVersion = seen and seen.version or 0
		s.viewed = if current(seen, pr) then table.clone(seen.files or {}) else {}
	end

	ui.effect(function()
		s.tick:get()
		local pr = s.pr
		if not pr then return end
		local saved = storage.drafts(pr.ref.url):get()
		local seen = storage.viewed(pr.ref.url):get()
		local draftsChanged = current(saved, pr) and (saved.version or 0) > s.draftVersion
		local viewedChanged = current(seen, pr) and (seen.version or 0) > s.viewVersion
		if draftsChanged then
			readDrafts(pr, saved)
			if s.section == "Review" then s.preview, s.editDraft = false, nil end
			if s.drawer and s.drawer.draft then s.drawer = nil end
		end
		if viewedChanged then readViewed(pr, seen) end
		if draftsChanged or viewedChanged then s.refresh() end
	end)

	local function deepLink(ref)
		local suffix = ref.suffix or ""
		if string.match(suffix, "^/files") or string.match(suffix, "^/changes") then s.section = "Code" end
		if string.match(suffix, "^/checks") or string.find(suffix, "check_run_id=", 1, true) then
			s.section = "Checks"
			s.checkRun = tonumber(string.match(suffix, "check_run_id=(%d+)"))
		end
		local comment = string.match(suffix, "#discussion_r(%d+)") or string.match(suffix, "#r(%d+)$")
		if comment then
			s.section, s.thread, s.linkComment = "Activity", nil, comment
		elseif string.match(suffix, "#issuecomment%-") or string.match(suffix, "#pullrequestreview%-") then
			s.section, s.thread = "Activity", "general"
			s.activityTarget = string.match(suffix, "#[%w%-]+")
		end
	end

	function s.open(ref, reload, review, page)
		if not ref then
			s.inboxError = "Enter a GitHub pull request URL or owner/repository#number."
			s.refresh()
			return
		end
		request += 1
		local token = request
		if not reload then
			s.pr, s.files, s.thread, s.drawer, s.line, s.side = nil, {}, "general", nil, nil, nil
			s.section, s.file, s.check, s.raw = "Overview", 1, 1, false
			s.target, s.checkRun, s.linkComment, s.checkId, s.revealThread = nil, nil, nil, nil, nil
			s.folded, s.expandedSteps, s.treeHidden, s.revealFile, s.treeOpen = {}, {}, false, true, false
			s.folders:set({})
			s.filterFiles:set("")
			s.filterThreads, s.checkScope, s.verdict = "All", "All", "COMMENT"
			s.activityTarget = "latest"
			s.preview, s.editDraft, s.agentPage, s.destination = false, nil, nil, "local"
			s.summary:set("")
			for _, key in offsets do s[key]:set(0) end
			if page and page.head then s.section, s.thread = page.section, page.thread
			elseif review then s.section = "Agent"
			else deepLink(ref) end
		end
		s.ref, s.loading, s.message = ref, true, nil
		local function show(pr, refreshing)
			local previous = s.pr
			local changed = (previous and (previous.headRefOid ~= pr.headRefOid or previous.baseRefOid ~= pr.baseRefOid))
				or (page and page.head and (page.head ~= pr.headRefOid or page.base ~= pr.baseRefOid))
			if not previous then s.checkId = page and page.check end
			if previous and not changed then
				if previous.index ~= pr.index and s.files[s.file] then s.target = s.files[s.file].filename end
				for id, cache in previous.jobs do
					if cache.job and cache.job.status == "completed" and not pr.jobs[id] then
						pr.jobs[id] = { job = cache.job, logs = cache.logs, notes = {}, notePage = 0 }
					end
				end
			end
			s.pr, s.loading, s.requests = pr, refreshing, {}
			s.files, s.pendingThreads = pr.index.files, {}
			if not previous or changed then
				s.target, s.invalid, s.replyTo, s.revealReply = nil, {}, {}, nil
				local revision = ref.url .. "/" .. pr.headRefOid .. "/" .. pr.baseRefOid
				s.buffers = s.history[revision] or {}
				s.history[revision] = s.buffers
				readDrafts(pr, storage.drafts(ref.url):peek())
				readViewed(pr, storage.viewed(ref.url):peek())
				if changed then
					s.section, s.line, s.drawer, s.preview, s.file = "Overview", nil, nil, false, 1
					s.folded, s.expandedSteps, s.revealFile = {}, {}, true
					s.folders:set({})
					s.verdict, s.agentPage, s.destination = "COMMENT", nil, "local"
					s.activityTarget = "latest"
					s.diffOffset:set(0)
					if pr.state == "OPEN" then s.message = "The diff changed. Review the latest changes before posting." end
				end
			end
			if not previous and page and page.head and not changed then
				for _, key in remembered do s[key] = page[key] end
				s.folders:set(page.folders or {})
				s.filterFiles:set(page.filterFiles or "")
				s.target = s.target or (page.path and not s.fileFor(page.path) and page.path or nil)
				for _, key in offsets do s[key]:set(page[key]) end
			end
			s.refresh()
		end
		local cached = not reload and api.cached(ref.url)
		if cached then
			show(cached, cached.expires <= os.time())
			if not s.loading then return end
		else
			s.refresh()
		end
		ui.task(function()
			local section = if s.section == "Activity" and s.thread ~= "general" then "Threads" else s.section
			local ok, pr = pcall(api.pull, ref, reload, section, #s.files == 0)
			if not active or token ~= request then return end
			if ok then
				show(pr, false)
			else
				s.loading, s.message = false, Github.reason(pr)
				s.refresh()
			end
		end)
	end

	function s.write(action, onSuccess, onFailure)
		if s.busy:peek() or not s.pr or s.loading then return end
		local pr = s.pr
		if pr.posting then
			zeron.toast("A GitHub update is already in progress.")
			return
		end
		pr.posting = true
		s.busy:set(true)
		s.message = nil
		ui.task(function()
			local ok, value = pcall(action)
			pr.posting = nil
			s.busy:set(false)
			if s.pr ~= pr then return end
			if ok then
				pr.expires = 0
				onSuccess(value)
				if active then s.open(pr.ref, true) end
			elseif active and onFailure then
				onFailure(Github.reason(value))
			elseif active then
				s.message = Github.reason(value)
				s.refresh()
			else
				zeron.toast(Github.reason(value))
			end
		end)
	end

	function s.start()
		local ref = props.tab and props.tab.data and props.tab.data.url
		if resume and resume.inboxExpiry then
			s.inbox, s.cursor, s.total, s.inboxExpiry = resume.inbox, resume.cursor, resume.total, resume.inboxExpiry
		end
		if ref then s.open(Github.parse(ref), false, props.tab.data.review)
		elseif resume and resume.ref then s.open(resume.ref, false, false, resume)
		elseif s.inboxExpiry and s.inboxExpiry > os.time() then s.refresh()
		elseif s.inboxExpiry then s.loadInbox(false, true)
		else s.loadInbox(false) end
	end

	return s
end

return M
