local Dialog = require("@ds/dialog").Dialog
local Select = require("@ds/select")
local Github = require("./github")
local U = require("./ui")

local methods = {
	{ value = "merge", label = "Create a merge commit" },
	{ value = "squash", label = "Squash and merge" },
	{ value = "rebase", label = "Rebase and merge" },
}

return function(s)
	local open = ui.use_state(false)
	local method = ui.use_state("")
	local result = ui.use_state(nil)
	local target, request = nil, 0

	local function failed(message)
		if Github.canMerge(target) then
			result:set({ error = message })
		else
			open:set(false)
			s.message = message
			s.refresh()
		end
	end

	function s.showMerge()
		local pr = s.pr
		if not pr or not Github.canMerge(pr) or s.loading or s.busy:peek() then return end
		target = pr
		request += 1
		local token = request
		result:set({})
		open:set(true)
		ui.task(function()
			local ok, info = pcall(s.api.mergeOptions, pr)
			if not open:peek() or token ~= request then return end
			if not ok then
				failed(Github.reason(info))
				return
			end
			local options = {}
			for _, item in methods do
				if info.methods[item.value] then table.insert(options, item) end
			end
			local preferred = string.lower(info.repository.viewerDefaultMergeMethod or "")
			method:set(if info.methods[preferred] then preferred else options[1].value)
			result:set({ info = info, options = options })
		end)
	end

	local function busy() return s.busy:get() end
	local function confirm()
		local data = result:peek()
		if not open:peek() or not data.info or s.pr ~= target then return end
		local selected = method:peek()
		s.write(function()
			s.api.merge(target, data.info, selected)
		end, function()
			open:set(false)
			s.inboxExpiry = 0
			if s.storage.sidebar then s.storage.sidebar.inboxExpiry = 0 end
			s.section = "Overview"
			s.zeron.toast("Pull request merged on GitHub")
		end, failed)
	end

	local function details()
		local data = result:peek()
		if data.error then
			return U.col(U.hint(data.error, "warning"),
				U.row(U.button("Open on GitHub", function() s.zeron.open_url(target.url) end, "secondary", "merge-external")))
		end
		local info = data.info
		if not info then return U.loading("Checking merge requirements") end
		return U.col(
			U.label(target.title),
			U.row(U.mono(info.headRefName), U.badge(string.sub(info.headRefOid, 1, 7)), U.icon("arrow-right"), U.mono(info.baseRefName, "primary")),
			if info.mergeStateStatus == "UNSTABLE" then U.hint("Some checks have failed or are still running.", "warning") else nil,
			Select { label = "Merge method", value = method, options = data.options, w_full = true, disabled = busy }
		)
	end

	return Dialog {
		open = open, icon = "git-merge", tone = "danger", hold = busy,
		title = function()
			open:get()
			return if target then `Merge {target.ref.repo} #{target.number}?` else "Merge pull request?"
		end,
		build = function()
			return ui.presence(function()
				local data = result:get()
				return if data.error then "error" elseif data.info then "ready" else "loading"
			end, details, { w_full = true })
		end,
		confirm = {
			label = "Confirm merge", busy = busy, keep_open = true, on_click = confirm,
			disabled = function()
				local data = result:get()
				return not data or not data.info or target ~= s.pr or s.loading
			end,
		},
	}
end
