local zeron = require("./zeron")("pr-review")
local Github = require("./github")
local PullLink = require("./pull_link")
local Agent = require("./agent")
local Badges = require("./badges")
local Links = require("@ds/links")

local storage = {
	drafts = function(url) return zeron.store("drafts-" .. url, nil) end,
	viewed = function(url) return zeron.store("viewed-" .. url, nil) end,
	agent = function(url) return zeron.store("review-" .. url, nil) end,
	chat = function(id) return zeron.store("chat-" .. id, nil) end,
	recent = zeron.store("last-review", nil),
}
local api = Github.new(zeron)
local Page = require("./page")(zeron, api, storage)
local openLinks = zeron.setting("open_pr_links")
local pagePanel

Links.opener = function(url)
	local ref = openLinks:peek() and PullLink.parse(url)
	local panel = ref and (zeron.context("panel") or pagePanel)
	if panel then
		panel.open_tab(PullLink.tab(ref))
	elseif string.match(url, "^https?://") then
		zeron.open_url(url)
	end
	return true
end

ui.override { module = "@app/screens/shell/plugin_links", with = "./plugin_links" }

Agent.register(zeron, storage)

zeron.page {
	id = "reviews",
	title = "Pull Requests",
	icon = "pull-request",
	build = function()
		pagePanel = zeron.context("panel")
		ui.on_cleanup(function() pagePanel = nil end)
		return Page {}
	end,
}

zeron.tab("pr-review", function(tab)
	return Page { tab = tab }
end)

local function openTab(panel, ref)
	local report = ref and storage.agent(ref.url):peek()
	panel.open_tab(PullLink.tab(ref, report and report.chat == panel.session))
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

Badges(zeron, api, storage, openTab)
