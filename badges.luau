local Badge = require("@ds/badge")
local PanelHome = require("@ds/panel_home")
local Github = require("./github")
local Control = require("@ds/control")
local U = require("./ui")

local checks = {
	passed = { label = "Passing", icon = "check-circle", kind = "passing" },
	failed = { label = "Failing", icon = "close-circle", kind = "failing" },
	running = { label = "Running", icon = "clock-circle", kind = "running" },
}

local function badge(pr, size, hovered, title)
	if pr.state == "unknown" then
		return Badge.Badge { tostring(pr.ref.number), icon = "pull-request", size = size }
	end
	return Badge.PullRequest {
		state = pr.state, number = pr.ref.number, size = size, title = title,
		lit = if hovered then function() return hovered:get() end else nil,
	}
end

local function button(pr, open, sidebar)
	local hovered = ui.use_state(false)
	return ui.row {
		theme = U.accentTheme, shrink = 0, pointer_events = "auto", cursor = "pointer", role = "link", focusable = true, focus = Control.ring,
		label = `Open {pr.ref.repo} #{pr.ref.number}, {pr.state}, {pr.title}`,
		on_hover = function(inside) hovered:set(inside) end,
		on_click = open,
		on_key = function(e)
			if (e.key == "Enter" or e.key == " ") and not (e.cmd or e.ctrl or e.alt) then
				open()
				return true
			end
		end,
		badge(pr, "sm", hovered, if sidebar then nil else pr.title),
	}
end

local function card(pr)
	return ui.row {
		w_full = true, items = "center", gap = "$space.2", theme = U.accentTheme,
		ui.div { w = 12, shrink = 0 },
		ui.text { pr.title, literal = true, grow = 1, min_w = 0, truncate = true,
			text_size = "$font.size.xs", color = "$text.secondary" },
		badge(pr, "sm"),
	}
end

local function details(pr, open)
	local name = if pr then `{pr.ref.repo} #{pr.ref.number}` else "Pull Requests"
	local title = if pr and pr.title ~= "" then pr.title else name
	local ci = pr and checks[if pr.ci == "pending" then "running" else pr.ci]
	return PanelHome.Row {
		id = "panel-pr-review", icon = "pull-request", label = title, on_click = open,
		name = if pr then `Open {name}, {pr.state}, {title}` else name,
		tooltip = if pr then name else nil,
		trail = if pr then ui.row {
			shrink = 0, gap = "$space.1", items = "center", theme = U.accentTheme,
			if ci then Badge.Badge {
				ci.label, label = `Checks {ci.kind}`, color = `$zeron.checks.{ci.kind}`, icon = ci.icon, size = "md",
			} else nil,
			badge(pr, "md"),
		} else nil,
	}
end

return function(zeron, api, storage, openTab)
	local visible = {}
	local demand = ui.state("pr-review.visible", 0)
	local function refresh()
		ui.task(api.fillBadges, visible)
	end
	ui.effect(function()
		demand:get()
		if next(visible) then ui.after(150, refresh) end
	end)
	zeron.every(300, refresh)

	local function build(panel, draw, sidebar)
		local session = panel.session
		local saved = storage.chat(session)
		local watched = if saved:peek() then nil else zeron.github.watch_pr(session)
		local source = ui.computed(function()
			local url = saved:get()
			local pr = if not url and watched then watched() else nil
			local ref = Github.parse(url or (pr and pr.url) or "")
			return if ref then { ref = ref, pr = pr } else nil
		end)
		ui.effect(function()
			local item = source:get()
			if not item or (item.pr and item.pr.state ~= "open") then return end
			visible[source] = { ref = item.ref, linked = not item.pr, details = not item.pr and draw == details }
			demand:add(1)
			ui.on_cleanup(function() visible[source] = nil end)
		end)
		local current = ui.computed(function()
			local item = source:get()
			if not item then return nil end
			local ref, live = item.ref, item.pr
			local extra = api.badge(ref.url) or {}
			local state = live and live.state or extra.state
			if state == "open" and (extra.state == "draft" or extra.state == "merged") then state = extra.state end
			return {
				ref = ref, state = state or "unknown", title = (live and live.title) or extra.title or ref.repo,
				ci = (live and live.ci) or extra.ci,
			}
		end)
		local function key()
			local pr = current:get()
			return if pr then `{pr.ref.url}/{pr.state}/{pr.ci or ""}/{pr.title}` else ""
		end
		return ui.presence(key, function()
			local pr = current:get()
			if not pr and draw ~= details then return ui.div {} end
			return draw(pr, function()
				if sidebar then zeron.open({ session = session }) end
				openTab(panel, pr and pr.ref)
			end, sidebar)
		end, if draw == details or draw == card then { w_full = true } else { shrink = 0 })
	end

	local function place(at, draw)
		zeron.place {
			at = at, shrink = if draw == button then 0 else nil,
			after = function()
				local panel = zeron.context("panel")
				if not panel or not panel.session then return ui.div {} end
				if at == ".session-title" then
					local show = zeron.live("sidebar_show_pr")
					return ui.show(function() return show() ~= false end, function()
						return build(panel, draw, true)
					end)
				end
				return build(panel, draw)
			end,
		}
	end

	place(".session-title", button)
	place(".session-card-end", card)
	place("#chat-composer >> hook:chat.composer.toolbar.start", button)
	place("slot:git.branch", button)
	place("#panel-home-project", details)
end
