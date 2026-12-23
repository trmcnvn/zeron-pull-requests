local original = require("@app-original/screens/shell/plugin_links")
local boundary = require("@app/screens/shell/boundary")
local route = require("@app/screens/shell/route")
local Links = require("@ds/links")
local Look = require("@ds/look")
local PullLink = require("./pull_link")

local settings = ui.shared("plugins.settings", {})
local pages = ui.shared("plugins.pages", {})
local external = false

local accent = ui.shared("plugin.pr-review.accent", {})
ui.effect(function()
	local choice = Look.find(Look.accent:get())
	accent:set({
		color = if choice.preset then ui.theme.get(`zeron.accents.{choice.value}`) else nil,
		throughout = Look.accented:get(),
	})
end)

local function enabled()
	for _, entry in settings:peek() do
		if entry.plugin == "pr-review" and entry.values and entry.values.open_pr_links then
			for _, page in pages:peek() do
				if page.plugin == "pr-review" and page.id == "reviews" then return true end
			end
		end
	end
	return false
end

local take = Links.take
function Links.take(url)
	local ref = not external and PullLink.parse(url)
	if ref and enabled() then
		local session = route.session:peek()
		local panel = session and boundary.load("@app/screens/panel")
		if panel and panel.open_plugin_tab then
			panel.open_plugin_tab(session, PullLink.tab(ref))
			Links.last:set(`app:{url}`)
			return true
		end
	end
	return take(url)
end

local links = table.clone(original)
function links.unclaimed(open)
	local previous = external
	external = true
	local ok, why = pcall(original.unclaimed, open)
	external = previous
	if not ok then error(why, 0) end
end

return links
