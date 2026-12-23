local Session = require("./session")
local Github = require("./github")
local Tabs = require("@ds/tabs")
local Select = require("@ds/select")
local Button = require("@ds/button")
local Text = require("@ds/text")
local Status = require("@ds/status")
local U = require("./ui")
local Inbox = require("./inbox")
local Merge = require("./merge")
local Details = {
	Overview = require("./overview"),
	Code = require("./code"),
	Activity = require("./threads").view,
	Checks = require("./checks"),
	Review = require("./review").view,
	Agent = require("./agent").view,
}

local function header(s)
	local pr = s.pr
	local count = 0
	for _, check in pr.checks do
		if Github.status(check) == "failed" then count += 1 end
	end
	local review = Button {
		id = "start-zeron", tone = "accent", size = "sm", label = "Review", tooltip = "Review with Zeron",
		on_click = function() s.go("Agent") end,
		if not s.tiny then U.icon("magic-stick", "$accent.text") else nil, "Review",
	}
	local merge = if Github.canMerge(pr) then Button {
		id = "merge-pr", tone = "secondary", size = "sm", label = "Merge", tooltip = "Merge pull request",
		disabled = function() return s.busy:get() or s.loading end, on_click = s.showMerge,
		if not s.tiny then U.icon("git-merge", "$success") else nil, "Merge",
	} else nil
	local nav = ui.use_state(if s.section == "Review" then "Activity" else s.section)
	local options = {
		{ value = "Overview", label = "Overview" },
		{ value = "Code", label = "Code", count = if not s.tiny then pr.changedFiles else nil },
		{ value = "Activity", label = "Activity", count = if not s.tiny then pr.totalCommentsCount else nil },
	}
	if pr.checkCount > 0 then
		table.insert(options, { value = "Checks", label = "Checks", count = if count > 0 then count else nil })
	end
	local extra = s.section == "Agent"
	if extra then table.insert(options, { value = "Agent", label = "Zeron" }) end
	local function go(value)
		if s.section ~= value then s.go(value) end
	end
	local function home() s.back() end
	local function copyNumber()
		ui.clipboard.write(tostring(pr.number))
		s.zeron.toast("PR number copied")
	end
	local function copyLink()
		ui.clipboard.write(pr.url)
		s.zeron.toast("PR link copied")
	end
	return ui.column {
		w_full = true, shrink = 0, gap = "$space.2", pt = "$space.2", px = if s.narrow then "$space.2" else "$space.4",
		ui.row {
			w_full = true, items = "center", gap = "$space.2",
			if not s.tab or not (s.tab.data and s.tab.data.url) then U.action("arrow-left", "All pull requests", home, "back-inbox", s.busy) else nil,
			ui.row {
				items = "center", grow = 1, basis = 0, min_w = 0, gap = "$space.1",
				Text { pr.ref.repo, truncate = true, shrink = 1, min_w = 0, weight = "$font.weight.medium" },
				Button {
					id = "copy-pr-number", tone = "ghost", size = "xs", shrink = 0,
					label = `Copy PR number {pr.number}`, tooltip = "Copy PR number", on_click = copyNumber, `#{pr.number}`,
				},
				if not s.narrow and s.section ~= "Overview" then U.ell(pr.title, true) else nil,
			},
			review, merge,
		},
		ui.row {
			w_full = true, gap = "$space.2", items = "center",
			if s.micro or (extra and s.narrow) then Select { value = nav, options = options, size = "sm", name = "Pull request page", w = 152, on_change = go }
			else Tabs { value = nav, options = options, label = "Pull request", size = "sm", on_change = go, rule = false },
			U.space(),
			if not s.narrow then U.hint(`{string.sub(pr.headRefOid, 1, 7)} · {U.age(pr.updatedAt)}`, "tertiary") else nil,
			if s.loading then ui.div { role = "status", label = "Refreshing pull request", w = ui.theme.get("zeron.icon_button.sm"), items = "center", justify = "center",
				Status.Spinner { size = 16, ink = "$accent" } }
			else U.action("refresh", "Refresh pull request", function() s.open(pr.ref, true) end, "refresh-pr", s.busy),
			U.action("copy", "Copy PR link", copyLink, "copy-pr-link"),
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
	local pr = s.pr
	if not Github.canReview(pr) then
		s.destination, s.preview, s.verdict = "local", false, "COMMENT"
	elseif pr.viewerDidAuthor and s.verdict ~= "COMMENT" then
		s.preview, s.verdict = false, "COMMENT"
	end
	if s.section == "Checks" and pr.checkCount == 0 then
		s.section, s.checkId, s.checkRun = "Overview", nil, nil
	end
	local function contents()
		if s.section == "Overview" and pr.body == nil then
			return U.wait(s, "description", "Reading description", function() s.api.description(pr) end)
		end
		if s.section == "Checks" and not pr.checksReady then
			return U.wait(s, "checks", "Reading checks", function() s.api.checks(pr) end)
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
		local merge = Merge(s)
		ui.after(0, s.start)
		local function bucket(width)
			return if width < 410 then 1 elseif width < 460 then 2 elseif width < 720 then 3 elseif width < 936 then 4 elseif width < 1180 then 5 else 6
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
			min_w = 0, min_h = 0, selectable = false, on_resize = resize, theme = U.accentTheme,
			ui.presence(key, function()
				local width = s.width:peek()
				s.micro, s.tiny, s.narrow, s.wide, s.large = width < 410, width < 460, width < 720, width >= 936, width >= 1180
				return Body { session = s }
			end, { w_full = true, h_full = true, min_h = 0 }),
			merge,
		}
	end)
end
