local Github = require("./github")
local U = require("./ui")
local Git = require("@ds/git")
local Progress = require("@ds/progress")
local Select = require("@ds/select")
local Text = require("@ds/text")

local function elapsed(from, to)
	local start = U.date(from)
	if not start then return 0 end
	return math.max(0, (U.date(to) or os.time(os.date("!*t"))) - start)
end

local function duration(seconds)
	if seconds >= 3600 then return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60)) end
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function runId(check)
	local run = check.checkSuite and check.checkSuite.workflowRun
	if not run then return nil end
	return string.match(check.detailsUrl or "", "/jobs?/(%d+)") or (check.databaseId and tostring(check.databaseId))
end

local function inspect(s, check, cache, logs)
	local pr = s.pr
	local id = runId(check)
	ui.task(function()
		if logs then
			local ok, raw = pcall(s.api.log, pr.ref, id)
			if ok then
				local list, count = {}, 0
				for line in string.gmatch(string.sub(raw, -80000), "[^\r\n]+") do
					count += 1
					table.insert(list, string.sub(string.gsub(line, "^%d%d%d%d%-%S+Z ", ""), 1, 480))
				end
				cache.log = {}
				for i = math.max(1, count - 99), count do table.insert(cache.log, list[i]) end
				cache.logError = nil
			else
				cache.logError = Github.reason(raw)
			end
			cache.loadingLog = false
		else
			if check.annotations and check.annotations.totalCount > 0 and check.databaseId then
				local ok, notes = pcall(s.api.annotations, pr.ref, check.databaseId)
				if ok then cache.notes = notes else cache.noteError = Github.reason(notes) end
			end
			if id then
				local ok, job = pcall(s.api.job, pr.ref, id)
				if ok then cache.job = job else cache.jobError = Github.reason(job) end
			end
			cache.pending = false
		end
		if s.pr == pr and s.pr.checks[s.check] == check and s.section == "Checks" then s.refresh() end
	end)
end

local function annotation(s, note, i)
	local path, line = note.path or "", note.start_line
	local index = s.fileFor(path)
	local canJump = line and path ~= ".github" and (not s.filesLoaded or (index and s.anchor(s.files[index], line, "RIGHT")))
	local label = if line then `{path}:{line}` else path
	local title = note.title
	local level = note.annotation_level
	return U.card(
		U.row(
			U.badge(if level == "failure" then "Failure" elseif level == "warning" then "Warning" else "Notice", if level == "failure" then "danger" elseif level == "warning" then "warning" else "info"),
			if path ~= ".github" then U.mono(label) else nil,
			if canJump then U.button("Open line", function() s.jump(path, line) end, "secondary", "annotation-" .. i)
			elseif note.blob_href and path ~= ".github" then U.action("arrow-up-right", "View source on GitHub", function() s.zeron.open_url(note.blob_href) end) else nil
		),
		if title and title ~= "" and not string.match(title, "^%.github#L") then U.label(title) else nil,
		Text { string.sub(note.message or "", 1, 3500), wrap = true, style = "caption", tone = "secondary" }
	)
end

local function steps(s, job)
	local list = {}
	local total = math.max(1, elapsed(job.started_at, job.completed_at))
	for _, step in job.steps or {} do
		local took = elapsed(step.started_at, step.completed_at)
		local phase = Github.status({ status = string.upper(step.status or ""), conclusion = if step.conclusion then string.upper(step.conclusion) else nil })
		local failed = phase == "failed"
		local color = if failed then "$danger" elseif phase == "passed" then "$success" else "$text.tertiary"
		local symbol = if failed then "close-circle" elseif phase == "passed" then "check-circle" elseif phase == "running" then "clock-circle" else "minus"
		table.insert(list, ui.row {
			w_full = true, items = "center", gap = "$space.3", py = "$space.1",
			U.icon(symbol, color),
			Text { step.name, min_w = 0, grow = 1, basis = 0, style = "caption", tone = if failed then "danger" else "primary", wrap = true },
			if not s.tiny then Progress.ProgressBar {
				w = if s.narrow then 52 else 104, value = function() return math.min(1, took / total) end,
				tone = if failed then "danger" else "neutral", size = "thin", label = step.name,
			} else nil,
			U.mono(duration(took)),
		})
	end
	return ui.column { w_full = true, gap = "$space.1", table.unpack(list) }
end

local function detail(s, check)
	local pr = s.pr
	local cache = s.jobs[check.id]
	local id = runId(check)
	if not cache then
		cache = { notes = {}, pending = id ~= nil or (check.annotations and check.annotations.totalCount > 0) }
		s.jobs[check.id] = cache
		if cache.pending then
			ui.after(0, function() inspect(s, check, cache, false) end)
		end
	end
	local job = cache.job
	local url = check.detailsUrl or check.targetUrl or check.url
	local took = elapsed(check.startedAt, check.completedAt)
	local flow = check.checkSuite and check.checkSuite.workflowRun
	local name = flow and flow.workflow and flow.workflow.name
	local details = {
		U.row(U.title(check.name or check.context), U.space(),
			if url then U.action("arrow-up-right", "Open check on GitHub", function() s.zeron.open_url(url) end, "open-check") else nil),
		U.row(U.checkBadge(check), U.badge(if check.isRequired then "Required" else "Optional"),
			if check.startedAt then U.mono(duration(took)) else nil,
			U.mono(string.sub(pr.headRefOid, 1, 7))),
	}
	if name then table.insert(details, U.hint(`{name}{if job and job.run_attempt then " · Attempt " .. job.run_attempt else ""}`)) end
	if check.description then table.insert(details, U.hint(check.description)) end
	if cache.pending then table.insert(details, U.loading("Loading check details")) end
	if cache.noteError then table.insert(details, U.hint(cache.noteError, "danger")) end
	if #cache.notes > 0 then
		local count = check.annotations.totalCount
		table.insert(details, U.row(U.label("Annotations"), U.badge(tostring(count))))
		for i, note in cache.notes do
			if i > 20 then break end
			table.insert(details, annotation(s, note, i))
		end
		if count > 20 then table.insert(details, U.hint(`Showing 20 of {count}. Open the check on GitHub for all annotations.`)) end
	end
	if cache.jobError then table.insert(details, U.hint(cache.jobError, "danger")) end
	local function toggle()
		cache.visible = not cache.visible
		if cache.visible and not cache.log and not cache.loadingLog then
			cache.loadingLog = true
			inspect(s, check, cache, true)
		end
		s.refresh()
	end
	if job then
		local anySteps = job.steps and #job.steps > 0
		table.insert(details, U.line())
		table.insert(details, U.row(U.label(if anySteps then "Job steps" else "No steps reported"), U.space(),
			U.button(if cache.visible then "Hide log" else "Show log", toggle, "secondary", "check-log")))
		if anySteps then table.insert(details, steps(s, job)) end
		if cache.visible then
			if cache.loadingLog then table.insert(details, U.loading("Reading job log"))
			elseif cache.logError then table.insert(details, U.hint(cache.logError, "danger"))
			elseif cache.log and #cache.log > 0 then
				table.insert(details, U.hint(`Last {#cache.log} log lines`))
				table.insert(details, Git.log(cache.log))
			else table.insert(details, U.hint("No log output yet.")) end
		end
	elseif not cache.pending and not cache.jobError and #cache.notes == 0 and not check.description then
		table.insert(details, U.hint("This provider did not report job steps or annotations."))
	end
	return ui.column { w_full = true, gap = "$space.3", table.unpack(details) }
end

return function(s)
	local checks = s.pr.checks
	if #checks == 0 then return U.empty("No checks reported", "Refresh to check for new results.") end
	local total = { failed = 0, passed = 0, running = 0, skipped = 0 }
	local options, items, required = {}, {}, 0
	for i, check in checks do
		if check.isRequired then required += 1 end
		if s.checkScope == "All" or check.isRequired then
			local status = Github.status(check)
			total[status] += 1
			table.insert(options, { value = i, label = (check.name or check.context) .. " · " .. status })
		end
	end
	if not checks[s.check] or (s.checkScope == "Required" and not checks[s.check].isRequired) then s.check = if options[1] then options[1].value else 1 end
	local selected = ui.use_state(s.check)
	local function choose(value)
		s.check = value
		s.refresh()
	end
	local function scope()
		s.checkScope = if s.checkScope == "All" then "Required" else "All"
		s.refresh()
	end
	local bar = U.row(
		U.badge(`{total.failed} failed`, if total.failed > 0 then "danger" else "neutral"),
		if total.running > 0 then U.badge(`{total.running} running`, "warning") else nil,
		U.badge(`{total.passed} passed`, "success"),
		if total.skipped > 0 then U.hint(`{total.skipped} skipped`) else nil,
		U.space(),
		if required > 0 or s.checkScope == "Required" then U.button(if s.checkScope == "All" then `Required only · {required}` else `All checks · {#checks}`, scope, "secondary", "check-filter") else nil
	)
	local top = U.pad(bar, true)
	if #options == 0 then return U.col(top, U.empty("No required checks")) end
	local body = detail(s, checks[s.check])
	if s.narrow then
		return ui.column { w_full = true, grow = 1, basis = 0, min_h = 0, top, U.line(),
			U.scroll(U.pad(U.col(Select { name = "Check", options = options, value = selected, size = "sm", w_full = true, on_change = choose }, body), true), "check-details") }
	end
	local last
	for _, option in options do
		local i = option.value
		local check = checks[i]
		local status = Github.status(check)
		if last ~= status then
			local heading = ({ failed = "Failed", passed = "Passed", skipped = "Skipped", running = "In progress" })[status]
			table.insert(items, ui.row { px = "$space.3", pt = "$space.3", pb = "$space.1", gap = "$space.2", U.label(heading), U.badge(tostring(total[status])) })
			last = status
		end
		table.insert(items, U.item("check-" .. i, option.label, s.check == i, function() choose(i) end,
			ui.column { w_full = true, gap = "$space.1",
				Text { check.name or check.context, truncate = true, w_full = true, weight = "$font.weight.medium" },
				U.row(U.hint(if check.isRequired then "Required" else "Optional", if status == "failed" and check.isRequired then "danger" else "tertiary"),
					U.space(), if check.startedAt then U.hint(duration(elapsed(check.startedAt, check.completedAt))) else nil) }))
	end
	return ui.column { w_full = true, grow = 1, min_h = 0, top, U.line(),
		ui.row { w_full = true, grow = 1, basis = 0, min_h = 0,
			ui.column { w = if s.wide then 292 else 232, shrink = 0, h_full = true, bg = "$surface.raised",
				U.scroll(ui.column { w_full = true, pb = "$space.4", table.unpack(items) }, "check-list") },
			ui.column { grow = 1, min_w = 0, basis = 0, U.scroll(U.pad(body), "check-details") },
		} }
end
