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
		commentsOffset = ui.use_state(0), checksOffset = ui.use_state(0), stepOffset = ui.use_state(0),
		section = "Overview", split = false, partSize = 600, filterThreads = "All", checkScope = "All",
	}
	local request = 0
	local active = true
	local remembered = { "section", "file", "thread", "filterThreads", "checkScope", "split", "chunk", "raw", "line", "side", "drawer", "verdict", "agentPage", "destination" }
	ui.on_cleanup(function()
		active = false
		if props.tab then return end
		local page = {
			ref = s.ref, history = s.history, search = s.search:peek(), filter = s.filter:peek(), inboxOffset = s.inboxOffset:peek(),
			inbox = s.inbox, cursor = s.cursor, total = s.total, inboxExpiry = s.inboxExpiry,
		}
		if s.pr then
			page.head, page.base = s.pr.headRefOid, s.pr.baseRefOid
			page.check = s.pr.checks[s.check] and s.pr.checks[s.check].id
			for _, key in remembered do page[key] = s[key] end
			for _, key in { "overviewOffset", "diffOffset", "fileOffset", "commentsOffset", "checksOffset", "stepOffset" } do page[key] = s[key]:peek() end
		end
		storage.sidebar = page
	end)

	function s.refresh()
		if active then s.tick:set(s.tick:peek() + 1) end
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
		if not more then
			s.inbox, s.cursor, s.total, s.inboxExpiry = {}, nil, nil, nil
			s.inboxOffset:set(0)
		end
		s.refresh()
		ui.task(function()
			local ok, data = pcall(api.inbox, filter, after, force)
			if not active or request ~= token then return end
			s.inboxBusy = false
			if ok then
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
		if not s.inboxExpiry or s.inboxExpiry <= os.time() or s.inboxBusy then s.loadInbox(false) else s.refresh() end
	end

	function s.openThreads()
		local count = 0
		for _, t in s.pr.threads do
			if not t.isResolved then count += 1 end
		end
		return count
	end

	function s.fileFor(path)
		for index, file in s.files do
			if file.filename == path then return index end
		end
		return nil
	end

	function s.lines(file)
		if not file then return {} end
		if not file.lines then
			file.lines = if file.patch and file.patch ~= "" then Git.parse(file.patch) else {}
		end
		return file.lines
	end

	function s.anchor(file, line, side)
		if not line then return nil end
		for i, l in s.lines(file) do
			if (side == "LEFT" and l.old == line) or (side ~= "LEFT" and l.new == line) then return i end
		end
		return nil
	end

	function s.jump(path, line, side, drawer)
		if not s.filesLoaded then
			s.target = { path = path, line = line, side = side, drawer = drawer }
			s.go("Code")
			return
		end
		local n = s.fileFor(path)
		if not n then
			zeron.toast("This file is outside the loaded diff.")
			return
		end
		s.diffOffset:set(0)
		s.raw = false
		s.file, s.line, s.side, s.drawer = n, line, side or "RIGHT", drawer
		s.chunk = math.floor(((s.anchor(s.files[n], line, side) or 1) - 1) / s.partSize)
		s.go("Code")
	end

	function s.discuss(t)
		s.thread, s.filterThreads = t.id, "All"
		s.go("Comments")
	end

	function s.loadFiles()
		local pr = s.pr
		if s.readingFiles or not pr then return end
		s.readingFiles, s.fileError = true, nil
		ui.task(function()
			local ok, result = pcall(api.files, pr)
			if not active or pr ~= s.pr then return end
			s.readingFiles = false
			if not ok then
				s.fileError = Github.reason(result)
			else
				s.files, s.filesLoaded = result, true
				if not s.files[s.file] then s.file = 1 end
				local target = s.target
				s.target = nil
				if target and s.section == "Code" then s.jump(target.path, target.line, target.side, target.drawer) end
			end
			s.refresh()
		end)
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
		if string.match(suffix, "^/files") then s.section = "Code" end
		if string.match(suffix, "^/checks") or string.find(suffix, "check_run_id=", 1, true) then
			s.section = "Checks"
			local id = tonumber(string.match(suffix, "check_run_id=(%d+)"))
			for i, check in s.pr.checks do
				if id and check.databaseId == id then s.check = i end
			end
		end
		local comment = string.match(suffix, "#discussion_r(%d+)") or string.match(suffix, "#r(%d+)$")
		if comment then
			for _, t in s.pr.threads do
				for _, item in t.comments.nodes do
					if string.match(item.url or "", "#discussion_r(%d+)$") == comment then
						s.section, s.thread = "Comments", t.id
						return
					end
				end
			end
			s.section = "Comments"
		elseif string.match(suffix, "#issuecomment%-") or string.match(suffix, "#pullrequestreview%-") then
			s.section, s.thread = "Comments", "general"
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
			s.pr, s.files, s.thread, s.drawer, s.line, s.side = nil, {}, nil, nil, nil, nil
			s.section, s.file, s.chunk, s.check, s.raw = "Overview", 1, 0, 1, false
			s.filterThreads, s.checkScope, s.verdict = "All", "All", "COMMENT"
			s.preview, s.editDraft, s.agentPage, s.destination = false, nil, nil, "local"
			s.summary:set("")
			s.fileOffset:set(0)
			s.diffOffset:set(0)
			s.overviewOffset:set(0)
			s.commentsOffset:set(0)
			s.checksOffset:set(0)
			s.stepOffset:set(0)
		end
		s.ref, s.loading, s.message, s.fileError = ref, true, nil, nil
		s.refresh()
		ui.task(function()
			local ok, pr = pcall(api.pull, ref, reload)
			if not active or token ~= request then return end
			if not ok then
				s.loading, s.message = false, Github.reason(pr)
				s.refresh()
				return
			end
			local changed = (s.pr and (s.pr.headRefOid ~= pr.headRefOid or s.pr.baseRefOid ~= pr.baseRefOid))
				or (page and page.head and (page.head ~= pr.headRefOid or page.base ~= pr.baseRefOid))
			local selected = s.pr and s.pr.checks[s.check]
			local checkId = if selected then selected.id else page and page.check
			s.pr, s.loading, s.jobs, s.readingFiles = pr, false, pr.jobs, false
			if checkId then
				s.check = 1
				for i, check in pr.checks do
					if check.id == checkId then s.check = i break end
				end
			end
			if not reload or changed then
				s.files, s.filesLoaded, s.target = {}, false, nil
				local revision = ref.url .. "/" .. pr.headRefOid .. "/" .. pr.baseRefOid
				s.buffers = s.history[revision] or {}
				s.history[revision] = s.buffers
				readDrafts(pr, storage.drafts(ref.url):peek())
				readViewed(pr, storage.viewed(ref.url):peek())
				if changed then
					s.section, s.line, s.drawer, s.chunk, s.preview, s.file = "Overview", nil, nil, 0, false, 1
					s.verdict, s.agentPage, s.destination = "COMMENT", nil, "local"
					s.diffOffset:set(0)
					s.message = "The diff changed. Review the latest changes before posting."
				end
			end
			if page and page.head and not changed then
				for _, key in remembered do s[key] = page[key] end
				for _, key in { "overviewOffset", "diffOffset", "fileOffset", "commentsOffset", "checksOffset", "stepOffset" } do s[key]:set(page[key]) end
			elseif review then s.section = "Agent"
			elseif not reload and not changed then deepLink(ref) end
			s.refresh()
		end)
	end

	function s.write(action, onSuccess)
		if s.busy:peek() or not s.pr or s.loading then return end
		local pr = s.pr
		s.busy:set(true)
		s.message = nil
		ui.task(function()
			local ok, value = pcall(action)
			if not active then return end
			s.busy:set(false)
			if s.pr ~= pr then return end
			if ok then
				onSuccess(value)
				s.open(pr.ref, true)
			else
				s.message = Github.reason(value)
				s.refresh()
			end
		end)
	end

	function s.start()
		local ref = props.tab and props.tab.data and props.tab.data.url
		if resume and resume.inboxExpiry and resume.inboxExpiry > os.time() then
			s.inbox, s.cursor, s.total, s.inboxExpiry = resume.inbox, resume.cursor, resume.total, resume.inboxExpiry
		end
		if ref then s.open(Github.parse(ref), false, props.tab.data.review)
		elseif resume and resume.ref then s.open(resume.ref, false, false, resume)
		elseif s.inboxExpiry then s.refresh()
		else s.loadInbox(false) end
	end

	return s
end

return M
