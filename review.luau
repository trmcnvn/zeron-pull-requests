local Checkbox = require("@ds/checkbox")
local Select = require("@ds/select")
local Github = require("./github")
local U = require("./ui")

local M = {}

local function key(path, side, line)
	return `note-{path}-{side}-{line}`
end

local function where(entry)
	return `{entry.path}:{entry.line}{if entry.side == "LEFT" then " (old)" else ""}`
end

function M.editor(s, file, drawer, close)
	local index = drawer.draft
	local draft = s.drafts[index]
	local side, line = s.side, s.line
	local name = key(file.filename, side, line)
	local field = U.field(s, name, draft and draft.body)
	local function cancel()
		s.buffers[name] = nil
		close()
	end
	local function save()
		local text = Github.trim(field:peek())
		if text == "" then return end
		s.drafts[if draft then index else #s.drafts + 1] = { path = file.filename, side = side, line = line, body = text }
		s.saveDrafts()
		cancel()
	end
	return U.col(
		U.row(U.label(if draft then "Edit draft" else "Add a comment"), U.space(), U.badge("Local")),
		U.mono(`{file.filename}:{line}{if side == "LEFT" then " (old)" else ""}`),
		U.note(field, "Write a review comment", 5),
		U.row(U.button("Cancel", cancel, "ghost", "cancel-note"), U.space(),
			U.button("Save draft", save, "accent", "save-note", function() return s.busy:get() or Github.trim(field:get()) == "" end))
	)
end

local function card(s, entries, i, agent, save)
	local entry = entries[i]
	local editing = s.editDraft == i
	local name = if agent then `finding-{agent.chat}-{i}` else key(entry.path, entry.side, entry.line)
	local field = if editing then U.field(s, name, entry.body) else nil
	local function finish()
		s.buffers[name], s.editDraft = nil, nil
		save()
	end
	local function edit()
		s.editDraft = if editing then nil else i
		s.refresh()
	end
	local function remove()
		table.remove(entries, i)
		finish()
	end
	local function update()
		entry.body = Github.trim(field:peek())
		finish()
	end
	local function show()
		s.jump(entry.path, entry.line, entry.side)
	end
	local function include(value)
		entry.excluded = not value
		save()
	end
	local valid = s.anchor(s.files[s.fileFor(entry.path)], entry.line, entry.side) ~= nil
	return U.card(
		U.row(
			if not s.preview then Checkbox { name = "Include " .. where(entry), value = function() return not entry.excluded end, on_change = include } else nil,
			U.mono(where(entry)), U.space(),
			if valid then U.button("Show in code", show, "ghost", "locate-" .. i) else nil,
			if not s.preview and not editing then U.action("pen", "Edit comment", edit, "edit-" .. i) else nil,
			if not s.preview and not editing then U.action("trash-bin-minimalistic", "Remove draft", remove, "remove-" .. i) else nil
		),
		if not valid then U.hint("This line is outside the loaded diff. Exclude this comment to continue.", "danger") else nil,
		if editing then U.col(U.note(field, "Edit review comment", 4),
			U.row(U.space(), U.button("Cancel", function() s.buffers[name] = nil edit() end, "ghost"),
				U.button("Save", update, "secondary", "save-edit", function() return Github.trim(field:get()) == "" end)))
		else U.md(entry.body)
	)
end

local labels = { COMMENT = "Comment", APPROVE = "Approve", REQUEST_CHANGES = "Request changes" }

function M.drafts(s, entries, agent, save, posted)
	local chosen, kept, cards, invalid = {}, {}, {}, false
	for i, entry in entries do
		if not entry.excluded then
			table.insert(chosen, { path = entry.path, line = entry.line, side = entry.side, body = entry.body })
			if not s.anchor(s.files[s.fileFor(entry.path)], entry.line, entry.side) then invalid = true end
		else
			table.insert(kept, entry)
		end
		if not s.preview or not entry.excluded then table.insert(cards, card(s, entries, i, agent, save)) end
	end
	local pr = s.pr
	local verdict = if agent then "COMMENT" else s.verdict
	local summaryKey = if agent then "agent-summary-" .. agent.chat else nil
	local field = if agent then U.field(s, summaryKey) else s.summary
	local function summary()
		local text = Github.trim(field:peek())
		if verdict == "COMMENT" and text == "" and #chosen > 0 then
			return if #chosen == 1 then "Please see the inline comment." else "Please see the inline comments."
		end
		return text
	end
	local function disabled()
		field:get()
		if agent and #chosen == 0 then return true end
		return s.busy:get() or s.editDraft ~= nil or invalid or pr.state ~= "OPEN"
			or (summary() == "" and ((verdict == "COMMENT" and #chosen == 0) or verdict == "REQUEST_CHANGES"))
	end
	local function post()
		if disabled() then return end
		local text = summary()
		s.write(function() return s.api.review(pr, verdict, text, chosen) end, function()
			if summaryKey then s.buffers[summaryKey] = nil end
			posted(kept)
			s.preview, s.editDraft = false, nil
			s.zeron.toast("Review posted on GitHub")
		end)
	end
	local function toggle()
		s.preview = not s.preview
		s.refresh()
	end
	local options = { { value = "COMMENT", label = "Comment" } }
	if not pr.viewerDidAuthor then
		table.insert(options, { value = "APPROVE", label = "Approve" })
		table.insert(options, { value = "REQUEST_CHANGES", label = "Request changes" })
	end
	local result = {}
	if s.preview then
		table.insert(result, U.title("Preview GitHub review"))
		table.insert(result, U.hint(`{pr.ref.repo} #{pr.number} · {string.sub(pr.headRefOid, 1, 7)} · {labels[verdict]} · {#chosen} inline {if #chosen == 1 then "comment" else "comments"}`))
		if summary() ~= "" then table.insert(result, U.md(summary())) end
	elseif agent then
		table.insert(result, U.note(field, "Review summary", 2))
	else
		local last = s.summary:peek()
		ui.effect(function()
			local nextValue = s.summary:get()
			if last ~= nextValue and s.pr == pr then
				last = nextValue
				s.saveDrafts()
			end
		end)
		table.insert(result, U.row(U.title("Your review"), U.space(), U.badge("Local drafts")))
		table.insert(result, Select { name = "Review decision", value = ui.use_state(verdict), options = options, size = "sm", w_full = true,
			on_change = function(v) s.verdict = v s.refresh() end })
		table.insert(result, U.note(s.summary, if verdict == "REQUEST_CHANGES" then "Explain the requested changes" else "Review summary", 4))
		if #entries == 0 then table.insert(result, U.row(U.hint("Use the + beside a line of code to add a draft."), U.space(),
			U.button("Open code", function() s.go("Code") end, "secondary", "add-drafts"))) end
	end
	if #entries > 0 and not s.preview then
		table.insert(result, U.hint(`{#chosen} of {#entries} {if #entries == 1 then "comment" else "comments"} selected for GitHub`))
	end
	for _, item in cards do table.insert(result, item) end
	if pr.state ~= "OPEN" then
		table.insert(result, U.hint("This pull request is closed. Drafts stay in Zeron.", "warning"))
	end
	table.insert(result, U.row(
		if s.preview then U.button("Back", toggle, "secondary", "back-review", s.busy) else nil,
		U.space(), if s.preview then U.button("Post review on GitHub", post, "accent", "post-review", disabled)
			else U.button("Preview review", toggle, "accent", "preview-review", disabled)
	))
	return ui.column { w_full = true, gap = "$space.4", table.unpack(result) }
end

function M.view(s)
	local function save()
		s.saveDrafts()
		s.refresh()
	end
	local function posted(kept)
		s.drafts, s.verdict = kept, "COMMENT"
		s.summary:set("")
		s.saveDrafts()
		s.section = "Overview"
	end
	local previous = {}
	if s.older then
		table.insert(previous, U.hint(`Drafts for the previous diff at {string.sub(s.older.head, 1, 7)} are excluded. Review the new diff and add any comments that still apply.`, "warning"))
		if s.older.summary and s.older.summary ~= "" then table.insert(previous, U.md(s.older.summary)) end
		for _, entry in s.older.entries or {} do table.insert(previous, U.card(U.mono(where(entry)), U.md(entry.body))) end
	end
	return U.scroll(ui.column {
		w_full = true, items = "center",
		ui.column { w_full = true, max_w = 850, p = if s.narrow then "$space.3" else "$space.6", gap = "$space.4",
			M.drafts(s, s.drafts, false, save, posted),
			table.unpack(previous),
		},
	}, "review-scroll")
end

return M
