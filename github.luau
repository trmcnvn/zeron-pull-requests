local PullLink = require("./pull_link")

local M = {}

local inbox = [[
query Inbox($query: String!, $after: String) {
  search(query: $query, type: ISSUE, first: 16, after: $after) {
    pageInfo { hasNextPage endCursor }
    issueCount
    nodes { ... on PullRequest {
      number title url isDraft updatedAt additions deletions reviewDecision
      author { login } repository { nameWithOwner }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    } }
  }
}]]

local access = [[
state isDraft isArchived locked viewerDidAuthor
repository { viewerPermission isArchived isLocked }
]]

local summary = access .. [[
number title url changedFiles totalCommentsCount updatedAt
]]

local checkSummary = [[
commits(last:1) { nodes { commit { statusCheckRollup { state contexts { totalCount } } } } }
]]

local mergeState = [[
headRefName baseRefName mergeable mergeStateStatus reviewDecision viewerCanMergeAsAdmin
isInMergeQueue isMergeQueueEnabled
]]

local description = mergeState .. "body author { login }"

local mergeInfo = access .. mergeState .. [[
canBeRebased
repository { viewerDefaultMergeMethod mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed }
]]

local paths = [[
files(first:100, after:$after) { pageInfo { hasNextPage endCursor } nodes { path changeType } }
]]

local locations = [[ {
  totalCount pageInfo { hasPreviousPage startCursor }
  nodes { id path line startLine originalLine originalStartLine diffSide startDiffSide isResolved isOutdated
    comments(first:1) { totalCount nodes { author { login } createdAt url pullRequestReview { id submittedAt } } }
  }
}
]]
local anchors = "reviewThreads(last:100, before:$before)" .. locations
local recentThreads = "reviewThreads(last:16, before:$before)" .. locations

local replies = [[
query Conversations($ids:[ID!]!, $after:String, $context:Boolean!, $bodies:Boolean!) {
  nodes(ids:$ids) {
    ... on PullRequestReviewThread {
      id viewerCanResolve viewerCanUnresolve viewerCanReply
      root: comments(first:1) @include(if:$context) { nodes { diffHunk } }
      comments(first:12, after:$after) @include(if:$bodies) {
        totalCount pageInfo { hasNextPage endCursor }
        nodes { id author { login } body createdAt url replyTo { author { login } } pullRequestReview { commit { abbreviatedOid url } } }
      }
    }
  }
}]]

local activity = [[
timelineItems(last:16, before:$before, itemTypes:[PULL_REQUEST_COMMIT, ISSUE_COMMENT, PULL_REQUEST_REVIEW, HEAD_REF_FORCE_PUSHED_EVENT]) {
  pageInfo { hasPreviousPage startCursor }
  nodes {
    __typename
    ... on PullRequestCommit {
      commit { abbreviatedOid url messageHeadline committedDate author { name user { login } } }
    }
    ... on IssueComment { id author { login } body createdAt url }
    ... on PullRequestReview {
      id author { login } body submittedAt state url commit { abbreviatedOid url } comments { totalCount }
    }
    ... on HeadRefForcePushedEvent {
      actor { login } createdAt beforeCommit { abbreviatedOid url } afterCommit { abbreviatedOid url }
    }
  }
}
]]

local checks = [[
commits(last:1) { nodes { commit { statusCheckRollup {
  state contexts(first:50, after:$after) {
    totalCount pageInfo { hasNextPage endCursor }
    nodes {
      ... on CheckRun {
        id databaseId name status conclusion startedAt completedAt detailsUrl url
        isRequired(pullRequestNumber:$number) annotations { totalCount }
        checkSuite { workflowRun { workflow { name } } }
      }
      ... on StatusContext { id context state description targetUrl isRequired(pullRequestNumber:$number) }
    }
  }
} } } }
]]

function M.trim(text: string): string
	return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

function M.parse(text: string): any
	local value = M.trim(text)
	local repo, number = string.match(value, "^([%w_.%-]+/[%w_.%-]+)#(%d+)$")
	return PullLink.parse(if repo then `https://github.com/{repo}/pull/{number}` else value)
end

function M.reason(why: any): string
	local message = if type(why) == "table" then why.message or why.reason else why
	local text = M.trim(tostring(message or "GitHub did not respond."))
	if string.find(text, "gh auth login", 1, true) or string.find(text, "not logged in", 1, true) then
		return "Sign in with the GitHub CLI on this device, then retry."
	end
	if string.find(text, "rate limit", 1, true) then
		return "GitHub rate limit reached. Try again later."
	end
	return if text ~= "" then string.sub(text, 1, 500) else "GitHub did not respond."
end

local function pageInfo(connection: any): string?
	local info = connection and connection.pageInfo
	return if info and info.hasNextPage then info.endCursor else nil
end

function M.rollup(pr: any): any
	local first = pr.commits and pr.commits.nodes[1]
	return first and first.commit.statusCheckRollup
end

local function permission(pr)
	local repo = pr.repository
	if not repo or repo.isArchived or repo.isLocked or pr.isArchived then return nil end
	return repo.viewerPermission
end

local function writer(role)
	return role == "WRITE" or role == "MAINTAIN" or role == "ADMIN"
end

function M.canMerge(pr)
	return pr.state == "OPEN" and pr.isDraft == false and writer(permission(pr))
end

function M.adminMergeAvailable(pr)
	return pr.viewerCanMergeAsAdmin and pr.mergeable == "MERGEABLE" and M.canMerge(pr)
end

function M.canReview(pr)
	return pr.state == "OPEN" and writer(permission(pr))
end

function M.canComment(pr)
	local role = permission(pr)
	return writer(role) or (not pr.locked and (role == "READ" or role == "TRIAGE" or role == "MODERATE"))
end

function M.status(check: any): string
	local phase = check.conclusion or check.state or check.status
	if phase == "SUCCESS" then return "passed" end
	if phase == "SKIPPED" or phase == "NEUTRAL" then return "skipped" end
	if phase == "IN_PROGRESS" or phase == "PENDING" or phase == "EXPECTED" or phase == "QUEUED" or phase == "WAITING" or phase == "REQUESTED" then
		return "running"
	end
	return "failed"
end

local function decode(text: string): any
	local ok, value = pcall(ui.json.decode, text)
	if not ok or type(value) ~= "table" then
		error("GitHub returned an incomplete response. Open the change on GitHub or retry.", 0)
	end
	return value
end

local function memoize(seconds, limit, fetch)
	local entries = {}
	local function peek(key)
		return entries[key]
	end
	local function get(key, force, ...)
		local item = entries[key]
		if item then
			if not force and item.expires > os.time() then return item end
			item.expires = 0
		end
		local data = fetch(...)
		local oldest, count = nil, 0
		for id, other in entries do
			count += 1
			if not oldest or other.expires < entries[oldest].expires then oldest = id end
		end
		if not entries[key] and count >= limit then entries[oldest] = nil end
		data.expires = os.time() + seconds
		entries[key] = data
		return data
	end
	return get, peek, function() table.clear(entries) end
end

function M.new(zeron: any): any
	local api = {}
	local pending = {}

	local function run(args: {string}, data: any?): string
		local input = if data then ui.json.encode(data) else nil
		local read = not data or (data.query and string.match(data.query, "^%s*query "))
		local key = if read then table.concat(args, "\0") .. (input or "") else nil
		local promise = key and pending[key]
		if not promise then
			promise = zeron.run("gh", args, {
				stdin = input, timeout = 50, env = { GH_PROMPT_DISABLED = "1", NO_COLOR = "1" },
			})
			if key then pending[key] = promise end
		end
		local ok, response = pcall(function() return promise:await() end)
		if key and pending[key] == promise then pending[key] = nil end
		if not ok then error(response, 0) end
		if response.status ~= 0 then
			error(M.reason(if response.stderr and response.stderr ~= "" then response.stderr else response.stdout), 0)
		end
		return response.stdout
	end

	local function graphql(query: string, variables: any): any
		local reply = decode(run({ "api", "graphql", "--hostname", "github.com", "--input", "-" }, { query = query, variables = variables }))
		if reply.errors and reply.errors[1] then error(M.reason(reply.errors[1]), 0) end
		return reply.data
	end

	local function get(path: string): any
		return decode(run({ "api", "--hostname", "github.com", path }))
	end

	local function post(path: string, body: any): any
		return decode(run({ "api", "--hostname", "github.com", "--method", "POST", path, "--input", "-" }, body))
	end

	local badges = ui.state("pr-review.badges", {})
	local retry = {}

	local function remember(url, pr, checked)
		local rollup = M.rollup(pr)
		local state = string.lower(pr.state or "open")
		badges:set_key(url, {
			title = pr.title, state = if state == "open" and pr.isDraft then "draft" else state,
			ci = rollup and M.status(rollup), checked = checked, expires = os.time() + 300,
		})
	end

	function api.badge(url)
		return badges:get()[url]
	end

	function api.fillBadges(visible)
		local now, batch = os.time(), {}
		for _, item in visible do
			local url = item.ref.url
			local wanted = batch[url]
			if not wanted or item.details or (item.linked and not wanted.linked) then batch[url] = item end
		end
		for url, entry in badges:peek() do
			local item = batch[url]
			if entry.expires <= now then
				if not item then badges:set_key(url, nil) end
			elseif item and (not item.linked or entry.title) and (not item.details or entry.checked) then
				batch[url] = nil
			end
		end
		for url, at in retry do
			if at > now then batch[url] = nil else retry[url] = nil end
		end
		local fields, keys = {}, {}
		for url, item in batch do
			local owner, name = string.match(item.ref.repo, "^([^/]+)/(.+)$")
			local key = `p{#fields + 1}`
			local select = if item.linked then "state isDraft title" else "isDraft"
			if item.details then select ..= " commits(last:1) { nodes { commit { statusCheckRollup { state } } } }" end
			table.insert(fields, `{key}: repository(owner:"{owner}",name:"{name}") \{ pullRequest(number:{item.ref.number}) \{ {select} \} \}`)
			keys[key], retry[url] = url, now + 120
		end
		if #fields == 0 then return end
		local ok, data = pcall(graphql, "query Badges { " .. table.concat(fields, " ") .. " }")
		if not ok then return end
		for key, url in keys do
			local pr = data[key] and data[key].pullRequest
			if pr then
				retry[url] = nil
				local current = badges:peek()[url]
				if not current or current.expires <= now or not current.checked then
					remember(url, pr, batch[url].details)
				end
			end
		end
	end

	local inboxPage, _, clearInbox = memoize(300, 12, function(filter, after)
		local result = graphql(inbox, { query = "is:pr is:open sort:updated-desc " .. filter, after = after }).search
		return { items = result.nodes, total = result.issueCount, cursor = pageInfo(result) }
	end)

	function api.inbox(filter, after, force)
		return inboxPage(filter .. "/" .. (after or ""), force, filter, after)
	end

	local function read(ref, operation, fields, pr, cursor)
		local owner, name = string.match(ref.repo, "^([^/]+)/(.+)$")
		local vars = { owner = owner, name = name, number = ref.number }
		local parameters = ""
		if string.find(fields, "$after", 1, true) then
			parameters = ", $after: String"
			vars.after = cursor
		end
		if string.find(fields, "$before", 1, true) then
			parameters ..= ", $before: String"
			vars.before = cursor
		end
		local query = "query " .. operation .. "($owner:String!, $name:String!, $number:Int!" .. parameters
			.. ") { repository(owner:$owner, name:$name) { pullRequest(number:$number) { headRefOid baseRefOid " .. fields .. " } } }"
		local result = graphql(query, vars)
		local data = result.repository and result.repository.pullRequest
		if not data then error("Pull request unavailable. Check the URL and your GitHub access.", 0) end
		if pr and (pr.headRefOid ~= data.headRefOid or pr.baseRefOid ~= data.baseRefOid) then
			error("The diff changed. Refresh the pull request to continue.", 0)
		end
		if pr and data.repository then
			pr.repository, pr.isArchived, pr.locked = data.repository, data.isArchived, data.locked
			pr.state, pr.isDraft, pr.viewerDidAuthor = data.state, data.isDraft, data.viewerDidAuthor
		end
		return data
	end

	local index = memoize(600, 3, function()
		return { files = {}, byPath = {}, patches = {} }
	end)

	function api.description(pr)
		local data = read(pr.ref, "Description", description, pr)
		for key, value in data do pr[key] = value end
	end

	local function addThreads(pr, cursor, result)
		if pr.moreThreads ~= cursor or (not cursor and pr.threadsReady) then return end
		local threads = result.nodes
		for _, thread in threads do
			thread.first = thread.comments.nodes[1] or {}
		end
		table.move(pr.threads, 1, #pr.threads, #threads + 1, threads)
		pr.threads, pr.threadsReady, pr.threadCount = threads, true, result.totalCount
		pr.moreThreads = if result.pageInfo.hasPreviousPage then result.pageInfo.startCursor else nil
	end

	local function addPaths(tree, cursor, result)
		if tree.cursor ~= cursor or tree.complete then return end
		for _, file in result.nodes do
			local status = if file.changeType == "DELETED" then "removed" else string.lower(file.changeType)
			table.insert(tree.files, { filename = file.path, status = status })
			tree.byPath[file.path] = #tree.files
		end
		tree.cursor = pageInfo(result)
		tree.complete = not tree.cursor
		tree.model = nil
	end

	function api.paths(pr, withThreads)
		local tree = pr.index
		local cursor = tree.cursor
		local both = withThreads and not cursor and not pr.threadsReady
		local data = read(pr.ref, if both then "Code" else "Paths", if both then paths .. anchors else paths, pr, cursor)
		if data.reviewThreads then addThreads(pr, nil, data.reviewThreads) end
		addPaths(tree, cursor, data.files)
	end

	function api.locate(pr, path)
		local tree = pr.index
		while not tree.byPath[path] and not tree.complete do api.paths(pr) end
		return tree.byPath[path]
	end

	function api.patch(pr, n)
		local tree = pr.index
		local file = tree.files[n]
		if file.detail then return file.detail end
		local data = get(`repos/{pr.ref.repo}/pulls/{pr.number}/files?per_page=1&page={n}`)[1]
		if not data or data.filename ~= file.filename then
			error("GitHub returned a different file. Refresh the pull request before reviewing this diff.", 0)
		end
		if not file.detail then
			file.detail = data
			table.insert(tree.patches, file)
			if #tree.patches > 16 then table.remove(tree.patches, 1).detail = nil end
		end
		return file.detail
	end

	function api.threads(pr, timeline)
		local cursor = pr.moreThreads
		local result = read(pr.ref, "Anchors", if timeline then recentThreads else anchors, pr, cursor).reviewThreads
		addThreads(pr, cursor, result)
	end

	function api.conversations(threads, after, compact)
		local ids, byId = {}, {}
		local bodies = after ~= nil
		for _, t in threads do
			if not t.loaded then bodies = true end
			table.insert(ids, t.id)
			byId[t.id] = t
		end
		local data = graphql(replies, { ids = ids, after = after, context = not compact and not after, bodies = bodies })
		for _, node in data.nodes do
			local t = byId[node.id]
			if not t then continue end
			byId[node.id] = nil
			if after and t.more ~= after then continue end
			t.viewerCanResolve, t.viewerCanUnresolve, t.viewerCanReply = node.viewerCanResolve, node.viewerCanUnresolve, node.viewerCanReply
			if node.root then t.diffHunk = (node.root.nodes[1] or {}).diffHunk or "" end
			if not node.comments or (not after and t.loaded) then continue end
			if after then
				for _, c in node.comments.nodes do table.insert(t.comments.nodes, c) end
			else
				t.comments = node.comments
			end
			t.loaded, t.more = true, pageInfo(node.comments)
		end
		if next(byId) then error("A conversation is unavailable. Refresh the pull request.", 0) end
	end

	local function addActivity(pr, cursor, result)
		if pr.moreActivity ~= cursor or (not cursor and pr.events) then return end
		local events = {}
		for _, item in result.nodes do
			if item.__typename == "PullRequestReview" and not item.submittedAt then continue end
			table.insert(events, item)
		end
		if pr.events then table.move(pr.events, 1, #pr.events, #events + 1, events) end
		local previous
		for _, item in events do
			if item.__typename == "PullRequestCommit" then previous = item.commit
			elseif item.__typename == "HeadRefForcePushedEvent" then previous = item.afterCommit
			elseif item.__typename == "IssueComment" then item.afterCommit = previous end
		end
		pr.events = events
		pr.moreActivity = if result.pageInfo.hasPreviousPage then result.pageInfo.startCursor else nil
	end

	function api.activity(pr)
		local cursor = pr.moreActivity
		local fields = if cursor or pr.threadsReady then activity else activity .. recentThreads
		local data = read(pr.ref, "Activity", fields, pr, cursor)
		if data.reviewThreads then addThreads(pr, nil, data.reviewThreads) end
		addActivity(pr, cursor, data.timelineItems)
	end

	local function addChecks(pr, cursor, data)
		local rollup = M.rollup(data)
		local result = rollup and rollup.contexts
		if pr.moreChecks ~= cursor or (not cursor and pr.checksReady) then return end
		pr.checkCount = if result then result.totalCount else 0
		pr.checksReady, pr.moreChecks = true, pageInfo(result)
		for _, check in (result and result.nodes or {}) do table.insert(pr.checks, check) end
		local rank = { failed = 1, running = 2, passed = 3, skipped = 4 }
		table.sort(pr.checks, function(a, b)
			local x, y = rank[M.status(a)], rank[M.status(b)]
			if x ~= y then return x < y end
			if a.isRequired ~= b.isRequired then return a.isRequired == true end
			return (a.name or a.context) < (b.name or b.context)
		end)
	end

	function api.checks(pr)
		local cursor = pr.moreChecks
		addChecks(pr, cursor, read(pr.ref, "Checks", checks, pr, cursor))
	end

	local pull, cached = memoize(120, 6, function(ref, section, needPaths)
		local threads = if section == "Code" or section == "Threads" then anchors elseif section == "Activity" then recentThreads else nil
		local fields = summary .. (threads or "reviewThreads { totalCount } ")
		fields ..= if section == "Checks" then checks else checkSummary
		if section == "Overview" then fields ..= description
		elseif section == "Activity" then fields ..= activity
		elseif section == "Code" and needPaths then fields ..= paths end
		local pr = read(ref, "Pull", fields)
		pr.ref, pr.jobs, pr.checks, pr.threads = ref, {}, {}, {}
		pr.threadCount = pr.reviewThreads.totalCount
		pr.index = index(ref.url .. "/" .. pr.headRefOid .. "/" .. pr.baseRefOid, false)
		pr.threadsReady = pr.threadCount == 0
		if threads then addThreads(pr, nil, pr.reviewThreads) end
		if pr.files then addPaths(pr.index, nil, pr.files) end
		if pr.changedFiles == 0 then pr.index.complete = true end
		local rollup = M.rollup(pr)
		pr.checkCount = if rollup then rollup.contexts.totalCount else 0
		if section == "Checks" then addChecks(pr, nil, pr) end
		if section == "Activity" then addActivity(pr, nil, pr.timelineItems) end
		pr.reviewThreads, pr.timelineItems, pr.files = nil, nil, nil
		remember(ref.url, pr, true)
		return pr
	end)

	api.cached = cached

	function api.pull(ref, force, section, needPaths)
		return pull(ref.url, force, ref, section, needPaths)
	end

	function api.annotations(ref, id, page)
		return get(`repos/{ref.repo}/check-runs/{id}/annotations?per_page=10&page={page}`)
	end

	function api.job(ref, id)
		return get(`repos/{ref.repo}/actions/jobs/{id}`)
	end

	function api.stepLog(ref, job, number)
		local path = `repos/{ref.repo}/actions/jobs/{job}/steps/{number}/logs`
		local raw = run({ "api", "--hostname", "github.com", "-H", "X-GitHub-Api-Version: 2026-03-10", path, "--allow-escape-sequences" })
		raw = string.gsub(raw, "^\239\187\191", "")
		raw = string.gsub(raw, "\27%][^\7\27]*[\7\27]\\?", "")
		raw = string.gsub(raw, "\27%[[%d;:?]*[ -/]*[@-~]", "")
		raw = string.gsub(raw, "[%z\1-\8\11\12\14-\31\127]", "")
		local lines = {}
		for line in string.gmatch(raw, "[^\r\n]+") do
			local value = string.gsub(line, "^%d%d%d%d%-%S+Z ", "")
			if value ~= "##[endgroup]" then table.insert(lines, value) end
		end
		return lines
	end

	function api.reply(id: string, text: string)
		graphql([[mutation($id: ID!, $body: String!) { addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $id, body: $body}) { comment { id } } }]], { id = id, body = text })
	end

	function api.resolve(id: string, resolved: boolean)
		local action = if resolved then "resolveReviewThread" else "unresolveReviewThread"
		graphql("mutation($id: ID!) { " .. action .. "(input: {threadId: $id}) { thread { id } } }", { id = id })
	end

	function api.comment(ref: any, text: string)
		post(`repos/{ref.repo}/issues/{ref.number}/comments`, { body = text })
	end

	function api.mergeOptions(pr)
		local current = read(pr.ref, "MergeOptions", mergeInfo, pr)
		local repo = current.repository
		if current.state ~= "OPEN" then error("This pull request is no longer open.", 0) end
		if current.isDraft then error("Mark this pull request ready for review before merging.", 0) end
		if not M.canMerge(current) then error("You cannot merge this pull request with the current GitHub account.", 0) end
		if current.isInMergeQueue then error("This pull request is already in the merge queue.", 0) end
		if current.isMergeQueueEnabled then error("Use the merge queue on GitHub for this branch.", 0) end
		local status = current.mergeStateStatus
		if current.mergeable == "CONFLICTING" or status == "DIRTY" then error("Resolve the merge conflicts first.", 0) end
		if status == "BEHIND" then error("Update the branch before merging.", 0) end
		if status == "BLOCKED" then
			if current.reviewDecision == "REVIEW_REQUIRED" then error("This pull request needs approval.", 0) end
			if current.reviewDecision == "CHANGES_REQUESTED" then error("A reviewer requested changes.", 0) end
			if M.adminMergeAvailable(current) then
				error("GitHub’s API reports a block. Your account can merge on GitHub. Check the requirements there before merging.", 0)
			end
			error("GitHub has blocked this merge. Check the branch requirements.", 0)
		end
		if current.mergeable ~= "MERGEABLE" or status == "UNKNOWN" then
			error("GitHub is still checking this merge. Try again shortly.", 0)
		end
		current.methods = {
			merge = repo.mergeCommitAllowed, squash = repo.squashMergeAllowed,
			rebase = repo.rebaseMergeAllowed and current.canBeRebased,
		}
		if not (current.methods.merge or current.methods.squash or current.methods.rebase) then
			error("No merge method is available for this pull request.", 0)
		end
		return current
	end

	function api.merge(pr, options, method)
		local current = api.mergeOptions(pr)
		if options.baseRefName ~= current.baseRefName or options.headRefName ~= current.headRefName then
			error("The target or source branch changed. Refresh the pull request before merging.", 0)
		end
		if not current.methods[method] then error("That merge method is no longer available.", 0) end
		local path = `repos/{pr.ref.repo}/pulls/{pr.number}/merge`
		local result = decode(run({ "api", "--hostname", "github.com", "--method", "PUT", path, "--input", "-" },
			{ sha = pr.headRefOid, merge_method = method }))
		if result.merged ~= true then error(result.message or "GitHub did not merge this pull request.", 0) end
		pr.state = "MERGED"
		remember(pr.ref.url, pr, true)
		clearInbox()
	end

	local function verified(pr, event)
		local path = `repos/{pr.ref.repo}/pulls/{pr.number}`
		local current = read(pr.ref, "Verify", access, pr)
		if current.state ~= "OPEN" then
			error("The pull request changed. Refresh and check the current diff before posting.", 0)
		end
		if event then
			if not M.canReview(current) then error("GitHub review is unavailable. Your drafts are still in Zeron.", 0) end
			if current.viewerDidAuthor and event ~= "COMMENT" then error("You can only comment on your own pull request.", 0) end
		elseif not M.canComment(current) then
			error("You cannot comment on this pull request with the current GitHub account.", 0)
		end
		return path
	end

	function api.inline(pr, comment)
		local path = verified(pr)
		local data = table.clone(comment)
		data.commit_id = pr.headRefOid
		return post(path .. "/comments", data)
	end

	function api.review(pr: any, event: string, text: string, comments: {any})
		local path = verified(pr, event)
		local data = { commit_id = pr.headRefOid, event = event }
		if text ~= "" then data.body = text end
		if #comments > 0 then data.comments = comments end
		return post(path .. "/reviews", data)
	end

	return api
end

return M
