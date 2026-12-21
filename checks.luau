local Github = require("./github")
local U = require("./ui")
local Select = require("@ds/select")
local Tabs = require("@ds/tabs")
local Text = require("@ds/text")
local Status = require("@ds/status")

local function duration(from, to)
	local start = U.date(from)
	if not start then return "" end
	local seconds = math.max(0, (U.date(to) or os.time(os.date("!*t"))) - start)
	if seconds >= 3600 then return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60)) end
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function workflow(check)
	local run = check.checkSuite and check.checkSuite.workflowRun
	return if run and run.workflow then run.workflow.name else "Other checks"
end

local function jobId(check)
	if not (check.checkSuite and check.checkSuite.workflowRun) then return nil end
	return string.match(check.detailsUrl or "", "/jobs?/(%d+)") or (check.databaseId and tostring(check.databaseId))
end

local function symbol(phase)
	if phase == "failed" then return U.icon("close-circle", "$danger") end
	if phase == "passed" then return U.icon("check-circle", "$success") end
	if phase == "running" then return Status.Spinner { size = 15, ink = "$warning" } end
	return U.icon("minus", "$text.tertiary")
end

local function annotation(s, note, i)
	local path, line = note.path or "", note.start_line
	local linked = path ~= "" and path ~= ".github"
	local label = if line then `{path}:{line}` else path
	local title, level = note.title, note.annotation_level
	return U.card(
		U.row(
			U.badge(if level == "failure" then "Failure" elseif level == "warning" then "Warning" else "Notice", if level == "failure" then "danger" elseif level == "warning" then "warning" else "info"),
			if linked then U.mono(label) else nil,
			if linked and line and (not s.pr.index.complete or s.fileFor(path)) then U.button("Open line", function() s.jump(path, line) end, "ghost", "annotation-" .. i)
			elseif linked and note.blob_href then U.action("arrow-up-right", "View source on GitHub", function() s.zeron.open_url(note.blob_href) end) else nil
		),
		if title and title ~= "" and not string.match(title, "^%.github#L") then U.label(title) else nil,
		Text { note.message or "", wrap = true, style = "caption", tone = "secondary" }
	)
end

local function notes(s, check, cache)
	local pr, number = s.pr, check.databaseId
	local key = "notes-" .. number
	local count = check.annotations.totalCount
	local function load()
		local page = cache.notePage + 1
		local result = s.api.annotations(pr.ref, number, page)
		if cache.notePage >= page then return end
		for _, item in result do table.insert(cache.notes, item) end
		cache.notePage = page
		cache.last = #result < 10 or #cache.notes >= count
	end
	local rows = {}
	if cache.notePage == 0 then return U.wait(s, key, "Reading annotations", load) end
	for i, note in cache.notes do table.insert(rows, annotation(s, note, i)) end
	if not cache.last then table.insert(rows, U.more(s, key, "More annotations", load)) end
	return U.col(table.unpack(rows))
end

local function output(line, i)
	local failure = string.match(line, "^##%[error%]") or string.match(line, "^Error:")
	local command = string.match(line, "^##%[group%]") or string.match(line, "^%[command%]")
	local text = string.gsub(line, "^##%[group%]", "")
	text = string.gsub(text, "^##%[error%]", "Error: ")
	return ui.row {
		w_full = true, items = "start", px = "$space.3", py = "$space.1", gap = "$space.3",
		bg = "$surface.raised", border_sides = if failure then { 0, 0, 0, 2 } else nil, border_color = "$danger",
		Text { tostring(i), style = "mono", tone = "tertiary", align = "right", w = 38, shrink = 0 },
		Text { text, style = "mono", tone = if failure then "danger" elseif command then "primary" else "secondary",
			wrap = true, grow = 1, basis = 0, min_w = 0, selectable = true },
	}
end

local function steps(s, cache)
	local pr, job = s.pr, cache.job
	local blocks, total = {}, 0
	for _, step in job.steps do
		local key = `{job.id}-{step.number}`
		local open = s.expandedSteps[key]
		local phase = Github.status({ status = string.upper(step.status), conclusion = step.conclusion and string.upper(step.conclusion) })
		local log = cache.logs[step.number]
		local extra = if open then math.max(1, if log then #log else 0) else 0
		table.insert(blocks, { first = total + 1, last = total + 1 + extra, step = step, key = key, open = open, phase = phase, log = log })
		total += 1 + extra
	end
	local function row(i)
		for _, b in blocks do
			if i > b.last then continue end
			local step = b.step
			if i == b.first then
				local function toggle()
					s.expandedSteps[b.key] = not b.open
					s.refresh()
				end
				return ui.column {
					w_full = true, shrink = 0,
					U.item("step-" .. step.number, (if b.open then "Collapse " else "Expand ") .. step.name, b.open == true, toggle,
						ui.row { w_full = true, items = "center", gap = "$space.3", py = "$space.1",
							U.icon(if b.open then "alt-arrow-down" else "alt-arrow-right"), symbol(b.phase),
							Text { step.name, min_w = 0, grow = 1, basis = 0, tone = if b.phase == "failed" then "danger" else "primary", wrap = true },
							U.mono(if b.phase == "skipped" then "Skipped" else duration(step.started_at, step.completed_at)),
						}),
					U.line(),
				}
			end
			if b.phase == "skipped" then return U.pad(U.hint("This step was skipped."), true) end
			if step.status ~= "completed" then return U.pad(U.hint("Refresh after this step finishes to read its log."), true) end
			if not b.log then
				return U.wait(s, "log-" .. b.key, "Reading step log", function()
					cache.logs[step.number] = s.api.stepLog(pr.ref, job.id, step.number)
				end)
			end
			if #b.log == 0 then return U.pad(U.hint("This step produced no output."), true) end
			return output(b.log[i - b.first], i - b.first)
		end
		return ui.div {}
	end
	return ui.list {
		id = "check-details", grow = 1, basis = 0, min_h = 0, w_full = true, offset = s.stepOffset,
		measured = true, height = 36, count = total, overscan = 2, ahead = 0, row = row,
	}
end

local function detail(s, check)
	local pr, id = s.pr, jobId(check)
	local key = id or check.id
	local cache = pr.jobs[key]
	if not cache then
		cache = { logs = {}, notes = {}, notePage = 0 }
		pr.jobs[key] = cache
	end
	local url = check.detailsUrl or check.targetUrl or check.url
	local count = check.annotations and check.annotations.totalCount or 0
	local notesKey = "annotations-" .. check.id
	local showNotes = count > 0 and (s.expandedSteps[notesKey] or not id)
	local function toggle()
		s.expandedSteps[notesKey] = not showNotes
		s.refresh()
	end
	local function body()
		if showNotes then return U.scroll(U.pad(notes(s, check, cache), s.narrow), "annotations") end
		if not id then return U.empty("No job steps", check.description or "Open this check on GitHub for provider details.") end
		if not cache.job then
			return U.wait(s, "job-" .. id, "Reading job steps", function() cache.job = s.api.job(pr.ref, id) end)
		end
		if not cache.job.steps or #cache.job.steps == 0 then return U.empty("No steps reported") end
		return steps(s, cache)
	end
	local job = cache.job
	return ui.column {
		grow = 1, basis = 0, min_w = 0, min_h = 0, w_full = s.narrow,
		ui.column { w_full = true, shrink = 0, gap = "$space.2", p = if s.narrow then "$space.3" else "$space.5",
			U.row(U.hint(workflow(check)), if job and job.run_attempt then U.hint("· Attempt " .. job.run_attempt) else nil,
				U.space(), if url then U.action("arrow-up-right", "Open check on GitHub", function() s.zeron.open_url(url) end, "open-check") else nil),
			U.title(check.name or check.context),
			U.row(U.checkBadge(check), if check.isRequired then U.badge("Required") else U.hint("Optional"),
				if check.startedAt then U.mono(duration(check.startedAt, check.completedAt)) else nil,
				U.space(), if count > 0 and id then U.button(if showNotes then "Job steps" else `Annotations · {count}`, toggle, "secondary", "annotations-toggle") else nil),
		},
		U.line(), body(),
	}
end

return function(s)
	local pr = s.pr
	local checks = pr.checks
	if #checks == 0 then return U.empty("No checks reported", "Refresh to check for new results.") end
	local totals = { failed = 0, passed = 0, running = 0, skipped = 0 }
	local options, required, groups, byName = {}, 0, {}, {}
	local selected
	for i, check in checks do
		if check.isRequired then required += 1 end
		if s.checkScope == "Required" and not check.isRequired then continue end
		local phase, name = Github.status(check), workflow(check)
		totals[phase] += 1
		if check.id == s.checkId or (s.checkRun and check.databaseId == s.checkRun) then selected = i end
		if not byName[name] then
			byName[name] = { name = name, jobs = {} }
			table.insert(groups, byName[name])
		end
		table.insert(byName[name].jobs, i)
		table.insert(options, { value = i, label = (check.name or check.context) .. " · " .. phase })
	end
	if not selected and s.checkRun and pr.moreChecks then
		return U.wait(s, "checks", "Locating check", function() s.api.checks(pr) end)
	end
	s.check = selected or (options[1] and options[1].value) or 1
	s.checkId, s.checkRun = checks[s.check].id, nil
	local function choose(i)
		s.checkId = checks[i].id
		s.stepOffset:set(0)
		s.refresh()
	end
	local function filter(key)
		s.checkScope = key
		s.checksOffset:set(0)
		s.stepOffset:set(0)
		s.refresh()
	end
	local function more()
		return U.more(s, "checks", "More checks", function() s.api.checks(pr) end)
	end
	local summary = U.row(
		if totals.failed > 0 then symbol("failed") else nil, if totals.failed > 0 then U.label(`{totals.failed} failed`) else nil,
		if totals.running > 0 then symbol("running") else nil, if totals.running > 0 then U.label(`{totals.running} running`) else nil,
		if totals.passed > 0 then symbol("passed") else nil, if totals.passed > 0 then U.label(`{totals.passed} passed`) else nil,
		if totals.skipped > 0 then U.hint(`{totals.skipped} skipped`) else nil,
		U.space(),
		if required > 0 or s.checkScope == "Required" then Tabs {
			value = ui.use_state(s.checkScope), label = "Check filter", size = "sm", look = "pill", on_change = filter,
			options = { { value = "All", label = "All", count = #checks }, { value = "Required", label = "Required", count = required } },
		} else nil
	)
	local function jobs()
		local rows = {}
		for _, group in groups do
			table.insert(rows, group.name)
			for _, i in group.jobs do table.insert(rows, i) end
		end
		return ui.column {
			w = U.railWidth, shrink = 0, h_full = true, border_sides = { 0, 1, 0, 0 }, border_color = "$border.subtle",
			ui.list {
				id = "check-list", w_full = true, grow = 1, min_h = 0, basis = 0, measured = true, height = 38, offset = s.checksOffset,
				count = #rows + (if pr.moreChecks then 1 else 0), overscan = 2, ahead = 0,
				row = function(n)
					local i = rows[n]
					if not i then return U.pad(more(), true) end
					if type(i) == "string" then
						return ui.row { w_full = true, px = "$space.3", pt = "$space.4", pb = "$space.2",
							Text { i, style = "caption", tone = "secondary", weight = "$font.weight.medium", wrap = true, min_w = 0 } }
					end
					local check = checks[i]
					local phase, name = Github.status(check), check.name or check.context
					return U.item("check-" .. i, name, s.check == i, function() choose(i) end,
						ui.row { w_full = true, gap = "$space.2", items = "center",
							symbol(phase), Text { name, min_w = 0, grow = 1, basis = 0, wrap = true, style = "caption", tone = if phase == "skipped" then "tertiary" else "primary" },
							if check.startedAt and phase ~= "skipped" then U.hint(duration(check.startedAt, check.completedAt), "tertiary") else nil,
						})
				end,
			},
		}
	end
	local picker = if #options > 0 and s.narrow then Select { name = "Check", options = options, value = ui.use_state(s.check), size = "sm", w_full = true, on_change = choose } else nil
	return ui.column {
		w_full = true, grow = 1, min_h = 0, basis = 0,
		U.pad(U.col(summary, picker, if pr.moreChecks and s.narrow then more() else nil), true), U.line(),
		ui.row { w_full = true, grow = 1, min_h = 0, basis = 0,
			if not s.narrow then jobs() else nil,
			if #options == 0 then U.empty("No required checks") else detail(s, checks[s.check]),
		},
	}
end
