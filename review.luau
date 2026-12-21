local Checkbox = require("@ds/checkbox")
local Select = require("@ds/select")
local Github = require("./github")
local U = require("./ui")

local M = {}

local function where(entry)
	local start = if entry.start_line then tostring(entry.start_line) .. "–" else ""
	return `{entry.path}:{start}{entry.line}{if entry.side == "LEFT" then " (old)" else ""}`
end

local function payload(entry)
	return {
		path = entry.path, line = entry.line, side = entry.side, body = entry.body,
		start_line = entry.start_line, start_side = entry.start_side,
	}
end

function M.editor(s, file, drawer, close)
	local index, pr = drawer.draft, s.pr
	local draft = s.drafts[index]
	local canComment = pr.state == "OPEN" and Github.canComment(pr)
	local canReview = Github.canReview(pr)
	local entry = { path = file.filename, line = s.line, side = s.side, start_line = drawer.start_line, start_side = drawer.start_side }
	local name = "note-" .. where(entry)
	local field = U.field(s, name, draft and draft.body)
	local function cancel()
		s.buffers[name] = nil
		close()
	end
	local function disabled()
		return s.busy:get() or s.loading or Github.trim(field:get()) == ""
	end
	local function save()
		if disabled() then return end
		entry.body = Github.trim(field:peek())
		entry.excluded = draft and draft.excluded
		s.drafts[if draft then index else #s.drafts + 1] = entry
		s.saveDrafts()
		cancel()
	end
	local function send()
		if disabled() or not canComment then return end
		entry.body = Github.trim(field:peek())
		s.write(function() return s.api.inline(pr, entry) end, function()
			s.buffers[name], s.drawer = nil, nil
			s.zeron.toast("Comment posted on GitHub")
		end)
	end
	local action = if draft or not canReview then "Save draft"
		elseif #s.drafts > 0 or s.summary:peek() ~= "" then "Add to review" else "Start review"
	return U.col(
		U.row(U.label(if draft then "Edit draft" elseif canComment then "Add a comment" else "Add a draft"), U.mono(where(entry))),
		U.note(field, "Write a review comment", 4),
		U.row(U.button("Cancel", cancel, "ghost", "cancel-note", s.busy), U.space(),
			if not draft and canComment then U.button("Comment on GitHub", send, "secondary", "post-inline", disabled) else nil,
			U.button(action, save, "accent", "save-note", disabled)),
		if not canReview then U.hint("Drafts stay in Zeron.")
		elseif not draft then U.hint("Review comments stay in Zeron until you submit the review.") else nil
	)
end

local function card(s, entries, i, agent, save, canReview)
	local entry = entries[i]
	local editing = s.editDraft == i
	local name = if agent then `finding-{agent.chat}-{i}` else "note-" .. where(entry)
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
	local valid = not s.invalid[where(entry)]
	return U.card(
		U.row(
			if canReview and not s.preview then Checkbox { name = "Include " .. where(entry), value = function() return not entry.excluded end, on_change = include } else nil,
			U.mono(where(entry)), U.space(),
			if valid then U.button("Show in code", show, "ghost", "locate-" .. i) else nil,
			if not s.preview and not editing then U.action("pen", "Edit comment", edit, "edit-" .. i) else nil,
			if not s.preview and not editing then U.action("trash-bin-minimalistic", "Remove draft", remove, "remove-" .. i) else nil
		),
		if canReview and not valid then U.hint("This line is outside the loaded diff. Exclude this comment to continue.", "danger") else nil,
		if editing then U.col(U.note(field, "Edit review comment", 4),
			U.row(U.space(), U.button("Cancel", function() s.buffers[name] = nil edit() end, "ghost"),
				U.button("Save", update, "secondary", "save-edit", function() return Github.trim(field:get()) == "" end)))
		else U.md(entry.body)
	)
end

local labels = { COMMENT = "Comment", APPROVE = "Approve", REQUEST_CHANGES = "Request changes" }
local options = {
	{ value = "COMMENT", label = labels.COMMENT },
	{ value = "APPROVE", label = labels.APPROVE },
	{ value = "REQUEST_CHANGES", label = labels.REQUEST_CHANGES },
}

function M.drafts(s, entries, agent, save, posted)
	local pr = s.pr
	local canReview = Github.canReview(pr)
	local chosen, kept, cards, invalid = {}, {}, {}, false
	for i, entry in entries do
		if not entry.excluded then
			table.insert(chosen, payload(entry))
			if s.invalid[where(entry)] then invalid = true end
		else
			table.insert(kept, entry)
		end
		if not s.preview or not entry.excluded then table.insert(cards, card(s, entries, i, agent, save, canReview)) end
	end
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
		return s.busy:get() or s.loading or s.editDraft ~= nil or invalid or not Github.canReview(pr)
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
		if s.preview then s.preview = false s.refresh() return end
		if disabled() then return end
		local section = s.section
		s.busy:set(true)
		s.message = nil
		ui.task(function()
			local ok, err = pcall(function()
				for _, entry in chosen do
					local n = s.api.locate(pr, entry.path)
					local file = n and s.api.patch(pr, n)
					if s.pr ~= pr or s.section ~= section then return end
					if not s.anchor(file, entry.line, entry.side)
						or (entry.start_line and not s.anchor(file, entry.start_line, entry.start_side)) then
						s.invalid[where(entry)] = true
						invalid = true
					end
				end
			end)
			s.busy:set(false)
			if s.pr ~= pr or s.section ~= section then return end
			if not ok then s.message = Github.reason(err) end
			s.preview = ok and not invalid
			s.refresh()
		end)
	end
	local result = {}
	if s.preview then
		table.insert(result, U.title("Preview GitHub review"))
		table.insert(result, U.hint(`{pr.ref.repo} #{pr.number} · {string.sub(pr.headRefOid, 1, 7)} · {labels[verdict]} · {#chosen} inline {if #chosen == 1 then "comment" else "comments"}`))
		if summary() ~= "" then table.insert(result, U.md(summary())) end
	elseif agent then
		if canReview then table.insert(result, U.note(field, "Review summary", 2)) end
	else
		ui.effect(function()
			if s.summary:get() ~= s.savedSummary and s.pr == pr then s.saveDrafts() end
		end)
		table.insert(result, U.row(U.action("arrow-left", "Back to comments", function() s.go("Comments") end, "back-comments"),
			U.title(if canReview then "Pending review" else "Local drafts"), U.space(), if canReview then U.badge("Local drafts") else nil))
		if canReview and not pr.viewerDidAuthor then
			table.insert(result, Select { name = "Review decision", value = ui.use_state(verdict), options = options, size = "sm", w_full = true,
				on_change = function(v) s.verdict = v s.refresh() end })
		end
		table.insert(result, U.note(s.summary, if not canReview then "Local notes" elseif verdict == "REQUEST_CHANGES" then "Explain the requested changes" else "Review summary", 4))
		if #entries == 0 then table.insert(result, U.row(U.hint("Use the + beside a line of code to add a draft."), U.space(),
			U.button("Open code", function() s.go("Code") end, "secondary", "add-drafts"))) end
	end
	if canReview and #entries > 0 and not s.preview then
		table.insert(result, U.hint(`{#chosen} of {#entries} {if #entries == 1 then "comment" else "comments"} selected for GitHub`))
	end
	for _, item in cards do table.insert(result, item) end
	if s.busy:get() then table.insert(result, U.loading(if s.preview then "Submitting review" else "Checking selected lines")) end
	if canReview then
		table.insert(result, U.row(
			if s.preview then U.button("Back", toggle, "secondary", "back-review", s.busy) else nil,
			U.space(), if s.preview then U.button("Post review on GitHub", post, "accent", "post-review", disabled)
				else U.button("Preview review", toggle, "accent", "preview-review", disabled)
		))
	end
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
