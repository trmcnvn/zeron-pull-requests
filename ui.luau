local Badge = require("@ds/badge")
local Button = require("@ds/button")
local Icon = require("@ds/icon")
local IconButton = require("@ds/icon_button").IconButton
local ListRow = require("@ds/list_row").ListRow
local Markdown = require("@ds/markdown")
local Palettes = require("@ds/palettes")
local People = require("@ds/people")
local Text = require("@ds/text")
local TextArea = require("@ds/text_area")
local Status = require("@ds/status")
local Git = require("@ds/git")
local Github = require("./github")

local U = { railWidth = 264 }

local accent = ui.shared("plugin.pr-review.accent", {})
U.accentTheme = ui.computed(function()
	local choice = accent:get()
	local theme = {}
	if choice.throughout == false then theme["zeron.accented.ink"] = "$text.primary" end
	if choice.color then
		local ink = Palettes.on(choice.color)
		local tint = Palettes.on(ink)
		theme["accent.text"] = ink
		theme["accent.hover"] = Palettes.mix(choice.color, tint, 0.1)
		theme["zeron.accent.active"] = Palettes.mix(choice.color, tint, 0.18)
		theme["zeron.pr.merged"] = "$accent"
	end
	return if next(theme) then theme else nil
end)

function U.space()
	return ui.div { grow = 1, min_w = 0 }
end

function U.row(...)
	return ui.row { w_full = true, gap = "$space.2", items = "center", flex_wrap = true, shrink = 0, ... }
end

function U.col(...)
	return ui.column { w_full = true, gap = "$space.3", shrink = 0, ... }
end

function U.card(...)
	return ui.column {
		w_full = true, shrink = 0, p = "$space.4", gap = "$space.3",
		rounded = "$radius.lg", bg = "$surface.raised", border = 1, border_color = "$border.subtle", ...,
	}
end

function U.scroll(body, id, offset)
	return ui.scroll {
		id = id, grow = 1, basis = 0, min_h = 0, w_full = true,
		offset = offset, body,
	}
end

function U.pad(child, small)
	return ui.column {
		w_full = true, shrink = 0, gap = "$space.4",
		p = if small then "$space.3" else "$space.5",
		child,
	}
end

function U.title(title)
	return Text { title, style = "title", wrap = true, shrink = 1, min_w = 0 }
end

function U.label(title)
	return Text { title, weight = "$font.weight.medium", wrap = true, shrink = 1, min_w = 0 }
end

function U.hint(text, tone)
	return Text {
		text, style = "caption", wrap = true, shrink = 1, min_w = 0,
		tone = if tone == "warning" then "secondary" else tone or "secondary",
		color = if tone == "warning" then "$warning" else nil,
	}
end

function U.mono(text, tone)
	return Text { text, style = "mono", tone = tone or "secondary", wrap = true, shrink = 1, min_w = 0, selectable = true }
end

function U.ell(text, strong)
	return Text {
		text, style = if strong then "body" else "caption", tone = if strong then "primary" else "secondary",
		weight = if strong then "$font.weight.medium" else nil, truncate = true, min_w = 0, grow = 1, basis = 0,
	}
end

function U.badge(label, tone, icon)
	return Badge.Badge { label, tone = tone or "neutral", icon = icon, size = "md" }
end

function U.icon(name, color)
	return Icon { name = name, size = 15, color = color or "$text.secondary" }
end

function U.button(title, action, tone, id, disabled)
	return Button {
		title, id = id, size = "sm", tone = tone or "secondary",
		disabled = disabled, on_click = action,
	}
end

function U.action(icon, label, action, id, disabled)
	return IconButton { id = id, label = label, icon = icon, size = "sm", on_click = action, disabled = disabled }
end

function U.item(id, label, active, open, content)
	return ListRow {
		id = id, label = label, selected = function() return active end, on_click = open,
		ui.column { w_full = true, px = "$space.3", py = "$space.2", content },
	}
end

function U.stat(data)
	return Badge.DiffStat { added = data.additions or 0, removed = data.deletions or 0 }
end

function U.author(author)
	return if author then author.login or "Ghost" else "Ghost"
end

function U.person(author)
	local user = U.author(author)
	return People.Person { id = user, name = user, size = 20 }
end

function U.date(iso)
	local y, m, d, h, min, sec = string.match(iso or "", "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not y then return nil end
	return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = tonumber(h), min = tonumber(min), sec = tonumber(sec) })
end

function U.age(iso)
	local time = U.date(iso)
	if not time then return "" end
	local seconds = math.max(0, os.time(os.date("!*t")) - time)
	if seconds < 60 then return "Just now" end
	if seconds < 3600 then return `{math.floor(seconds / 60)}m ago` end
	if seconds < 86400 then return `{math.floor(seconds / 3600)}h ago` end
	if seconds < 86400 * 30 then return `{math.floor(seconds / 86400)}d ago` end
	return string.sub(iso, 1, 10)
end

function U.md(text)
	return Markdown { text = text, breaks = true, small = true, image = function() return nil end }
end

function U.empty(title, detail, action)
	return ui.column {
		w_full = true, p = "$space.6", gap = "$space.3", items = "center",
		U.label(title), if detail then U.hint(detail) else nil, action,
	}
end

function U.loading(label)
	return ui.row {
		role = "status", label = label, w_full = true, p = "$space.6", gap = "$space.2", items = "center", justify = "center",
		Status.Spinner { size = 17, ink = "$accent" }, U.hint(label),
	}
end

function U.wait(s, key, label, load, refresh)
	refresh = refresh or s.refresh
	local errorText = s.requests[key]
	if type(errorText) == "string" then
		return U.empty("Could not load data", errorText, U.button("Retry", function()
			s.requests[key] = nil
			s.request(key, load, refresh)
			refresh()
		end, "secondary", "retry-" .. key))
	end
	s.request(key, load, refresh)
	return U.loading(label)
end

function U.more(s, key, label, load, refresh)
	refresh = refresh or s.refresh
	if s.requests[key] then return U.wait(s, key, "Loading more", load, refresh) end
	return U.button(label, function() s.request(key, load, refresh) refresh() end, "ghost", "more-" .. key)
end

function U.line()
	return Git.rule()
end

function U.visible(text)
	if not text or not string.find(text, "<!--", 1, true) then return text or "" end
	local lines, fence, hidden = {}, nil, false
	for line in string.gmatch(text .. "\n", "(.-)\n") do
		local mark = string.match(line, "^%s*(```+)") or string.match(line, "^%s*(~~~+)")
		if fence or (mark and not hidden) then
			if not fence then fence = mark
			elseif mark and string.sub(mark, 1, #fence) == fence then fence = nil end
			table.insert(lines, line)
		else
			local pos, shown = 1, ""
			while pos <= #line do
				if hidden then
					local stop = string.find(line, "-->", pos, true)
					if not stop then break end
					hidden, pos = false, stop + 3
				else
					local start = string.find(line, "<!--", pos, true)
					if not start then shown ..= string.sub(line, pos) break end
					local _, finish = string.find(line, "`[^`]*`", pos)
					if finish and finish >= start and (string.find(line, "`", pos, true) or start) < start then
						shown ..= string.sub(line, pos, finish)
						pos = finish + 1
					else
						shown ..= string.sub(line, pos, start - 1)
						hidden, pos = true, start + 4
					end
				end
			end
			if not hidden or shown ~= "" then table.insert(lines, shown) end
		end
	end
	return Github.trim(table.concat(lines, "\n"))
end

function U.checkBadge(check)
	local status = Github.status(check)
	local tones = { failed = "danger", passed = "success", running = "warning", skipped = "neutral" }
	local icons = { failed = "close-circle", passed = "check-circle", running = "clock-circle", skipped = "minus" }
	local detail = { CANCELLED = "Cancelled", TIMED_OUT = "Timed out", ACTION_REQUIRED = "Action required",
		STALE = "Stale", NEUTRAL = "Neutral", STARTUP_FAILURE = "Startup failed", QUEUED = "Queued", WAITING = "Waiting" }
	local title = detail[check.conclusion or check.status] or string.upper(string.sub(status, 1, 1)) .. string.sub(status, 2)
	return U.badge(title, tones[status], icons[status])
end

function U.field(s, key, initial)
	local buffers = s.buffers
	local field = ui.use_state(buffers[key] or initial or "")
	ui.effect(function() buffers[key] = field:get() end)
	return field
end

function U.showEditor()
	local pending = true
	return function(_, el)
		if not pending then return end
		pending = false
		ui.after(0, function()
			if not el.mounted then return end
			el:focus({ scroll = false })
			el:scroll_into_view({ block = "center", animate = false })
		end)
	end
end

function U.note(state, label, rows)
	return TextArea {
		name = label, value = state, placeholder = label, rows = rows or 3,
		max_rows = math.max(rows or 3, 12), size = "sm", w_full = true, dictation = false,
	}
end

return U
