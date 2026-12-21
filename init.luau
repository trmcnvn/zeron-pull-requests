local zeron = require("./zeron")("pr-review")
local Github = require("./github")
local Agent = require("./agent")
local PanelHome = require("@ds/panel_home")
local Links = require("@ds/links")

local storage = {
	drafts = function(url) return zeron.store("drafts-" .. url, nil) end,
	viewed = function(url) return zeron.store("viewed-" .. url, nil) end,
	agent = function(url) return zeron.store("review-" .. url, nil) end,
	chat = function(id) return zeron.store("chat-" .. id, nil) end,
	recent = zeron.store("last-review", nil),
}
local Page = require("./page")(zeron, Github.new(zeron), storage)

Links.opener = function(url)
	if string.match(url, "^https?://") then zeron.open_url(url) end
	return true
end

Agent.register(zeron, storage)

zeron.page {
	id = "reviews",
	title = "PR Review",
	icon = "pull-request",
	build = function() return Page {} end,
}

zeron.tab("pr-review", function(tab)
	return Page { tab = tab }
end)

local function openTab(panel, ref)
	local session = panel.session
	local url = ref and ref.url
	local target = if ref then url .. ref.suffix else nil
	local report = url and storage.agent(url):peek()
	panel.open_tab {
		kind = "pr-review", icon = "pull-request",
		title = if ref then `{ref.repo} #{ref.number}` else "PR Review",
		data = { url = target, key = target or "inbox", review = report and report.chat == session },
	}
end

zeron.tool {
	name = "open_pull_request",
	run = function(args, call)
		local ref = Github.parse(args.url or "")
		if not ref then error("Enter a GitHub PR URL or owner/repo#number.", 0) end
		if not call.chat then error("Run this tool from a Zeron chat.", 0) end
		local panel = zeron.context("panel")
		if not panel or panel.session ~= call.chat then error("Open this chat in Zeron to show its PR panel.", 0) end
		openTab(panel, ref)
		return { opened = ref.url .. ref.suffix }
	end,
}

zeron.place {
	at = "#panel-home-info",
	after = function()
		local panel = zeron.context("panel")
		if not panel or not panel.session then return ui.div {} end
		local session = panel.session
		local chat = storage.chat(session)
		local watched = zeron.github.watch_pr(session)
		local function target()
			local url = chat:get()
			local pr = watched()
			return Github.parse(url or (pr and pr.url) or "")
		end
		local function title()
			local ref = target()
			return if ref then `PR Review · {ref.repo} #{ref.number}` else "PR Review"
		end
		local function open()
			openTab(panel, target())
		end
		return ui.column { w_full = true, pt = "$space.1",
			PanelHome.Row { id = "panel-pr-review", icon = "pull-request", label = title, name = title, on_click = open } }
	end,
}
