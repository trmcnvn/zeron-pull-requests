local Session = require("./session")
local Github = require("./github")
local Tabs = require("@ds/tabs")
local Select = require("@ds/select")
local Text = require("@ds/text")
local Button = require("@ds/button")
local U = require("./ui")
local Inbox = require("./inbox")
local Details = {
	Overview = require("./overview"),
	Code = require("./code"),
	Comments = require("./threads").view,
	Checks = require("./checks"),
	Review = require("./review").view,
	Agent = require("./agent").view,
}

local function header(s)
	local pr = s.pr
	local n = #s.drafts
	local count = 0
	for _, check in pr.checks do
		if Github.status(check) == "failed" then count += 1 end
	end
	local actions = ui.row {
		shrink = 0, gap = "$space.1", items = "center",
		Button {
			id = "start-zeron", tone = if s.section == "Agent" then "secondary" else "ghost",
			size = "sm", label = "Review with Zeron", tooltip = "Review with Zeron",
			on_click = function() s.go("Agent") end,
			U.icon("magic-stick", "$accent"),
			if not s.tiny then Text { "Review with Zeron", style = "caption", tone = "accent" } else nil,
		},
		U.button(if n > 0 then `Review · {n}` else "Review", function() s.go("Review") end, "accent", "my-review"),
	}
	local nav = ui.use_state(s.section)
	local options = {
		{ value = "Overview", label = "Overview" },
		{ value = "Code", label = "Code", count = if not s.tiny then pr.changedFiles else nil },
		{ value = "Comments", label = "Comments", count = if not s.tiny then s.openThreads() else nil },
		{ value = "Checks", label = "Checks", count = if count > 0 then count else nil },
	}
	local extra = s.section == "Agent" or s.section == "Review"
	if extra then table.insert(options, { value = s.section, label = if s.section == "Agent" then "Zeron" else "Review" }) end
	local function go(value)
		if s.section ~= value then s.go(value) end
	end
	local function home() s.back() end
	return ui.column {
		w_full = true, shrink = 0, gap = "$space.2", pt = "$space.2", px = if s.narrow then "$space.2" else "$space.4",
		ui.row {
			w_full = true, items = "center", gap = "$space.2",
			if not s.tab or not (s.tab.data and s.tab.data.url) then U.action("arrow-left", "All pull requests", home, "back-inbox", s.busy) else nil,
			U.ell(if s.narrow or s.section == "Overview" then `{pr.ref.repo} #{pr.number}` else `{pr.ref.repo}  /  #{pr.number}   {pr.title}`, true),
			actions,
		},
		ui.row {
			w_full = true, gap = "$space.2", items = "center",
			if s.micro or (extra and s.narrow) then Select { value = nav, options = options, size = "sm", name = "Pull request page", w = 152, on_change = go }
			else Tabs { value = nav, options = options, label = "Pull request", size = "sm", on_change = go, rule = false },
			U.space(),
			if not s.narrow then U.hint(`{string.sub(pr.headRefOid, 1, 7)} · {U.age(pr.updatedAt)}`, "tertiary") else nil,
			U.action("refresh", "Refresh pull request", function() s.open(pr.ref, true) end, "refresh-pr", function() return s.busy:get() or s.loading end),
			U.action("arrow-up-right", "Open on GitHub", function() s.zeron.open_url(pr.url) end, "open-github"),
		},
	}
end

local Body = ui.component(function(props)
	local s = props.session
	if not s.ref then return Inbox(s) end
	if not s.pr then
		return ui.column {
			w_full = true, h_full = true, p = "$space.3", items = "start",
			if not s.tab or not (s.tab.data and s.tab.data.url) then U.button("All pull requests", s.back, "ghost", "back-inbox") else nil,
			if s.loading then U.loading(`Opening {s.ref.repo} #{s.ref.number}`)
			else U.empty("Could not open this PR", s.message, U.button("Retry", function() s.open(s.ref) end)),
		}
	end
	local function contents()
		if s.loading then return U.loading("Refreshing pull request") end
		local report = s.section == "Agent" and s.storage.agent(s.ref.url):peek()
		local needFiles = s.section == "Code" or (s.section == "Review" and #s.drafts > 0) or (report and report.entries and #report.entries > 0)
		if needFiles and not s.filesLoaded then
			if s.fileError then return U.empty("Could not load files", s.fileError, U.button("Retry", function() s.fileError = nil s.refresh() end)) end
			ui.after(0, s.loadFiles)
			return U.loading("Reading changed files")
		end
		return Details[s.section](s)
	end
	return ui.column {
		id = "review-view", w_full = true, h_full = true, min_h = 0,
		header(s), U.line(),
		if s.message then U.pad(U.hint(s.message, "danger"), true) else nil,
		contents(),
	}
end)

return function(zeron, api, storage)
	return ui.component(function(props)
		local s = Session.new(zeron, api, storage, props)
		ui.after(0, s.start)
		local function bucket(width)
			return if width < 380 then 1 elseif width < 460 then 2 elseif width < 720 then 3 elseif width < 936 then 4 elseif width < 1180 then 5 else 6
		end
		local function key()
			local size = bucket(s.width:get())
			local report = ""
			if s.ref then
				local r = storage.agent(s.ref.url):get()
				report = if r then (r.chat or "") .. (r.status or "") .. tostring(r.version or 0) else ""
			end
			return `{size}/{s.tick:get()}/{report}`
		end
		local widthNow = 0
		local function resize(size)
			local w = math.floor(size.w)
			if w <= 0 or w == widthNow then return end
			widthNow = w
			if s.width:peek() == 0 then s.width:set(w)
			elseif bucket(w) ~= bucket(s.width:peek()) then
				ui.after(100, function()
					if w == widthNow then s.width:set(w) end
				end)
			end
		end
		local inset = if props.tab then 0 else 38 - (ui.theme.get("zeron.inset.gap") or 4)
		return ui.column {
			id = "pr-review", absolute = true, top = -inset, bottom = 0, left = 0, right = 0,
			min_w = 0, min_h = 0, selectable = false, on_resize = resize,
			ui.presence(key, function()
				local width = s.width:peek()
				s.micro, s.tiny, s.narrow, s.wide, s.large = width < 380, width < 460, width < 720, width >= 936, width >= 1180
				return Body { session = s }
			end, { w_full = true, h_full = true, min_h = 0 }),
		}
	end)
end
