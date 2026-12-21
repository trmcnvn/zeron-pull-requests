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

zeron.place {
	at = "slot:zeron.panel.details",
	after = function()
		local details = zeron.context("panel_details")
		local panel = zeron.context("panel")
		if not details or not details.session or not panel then return ui.div {} end
		local session = details.session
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
			local ref = target()
			local report = ref and storage.agent(ref.url):peek()
			panel.open_tab {
				kind = "pr-review", title = title(), icon = "pull-request",
				data = { url = ref and ref.url, session = session, review = report and report.chat == session },
			}
		end
		return ui.column { w_full = true, pt = "$space.1",
			PanelHome.Row { id = "panel-pr-review", icon = "pull-request", label = title, name = title, on_click = open } }
	end,
}
