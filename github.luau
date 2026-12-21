local M = {}

local inbox = [[
query Inbox($query: String!, $after: String) {
  search(query: $query, type: ISSUE, first: 30, after: $after) {
    pageInfo { hasNextPage endCursor }
    issueCount
    nodes { ... on PullRequest {
      number title url isDraft updatedAt additions deletions reviewDecision
      author { login } repository { nameWithOwner }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    } }
  }
}]]

local detail = [[
query Pull($owner: String!, $name: String!, $number: Int!, $threads: String, $checks: String) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      number title url body state isDraft additions deletions changedFiles updatedAt
      author { login } viewerDidAuthor mergeable mergeStateStatus reviewDecision
      headRefName baseRefName headRefOid baseRefOid
      comments(last: 60) { totalCount nodes { id author { login } body createdAt url } }
      reviews(last: 60) { totalCount nodes { id author { login } body submittedAt state url } }
      reviewThreads(first: 50, after: $threads) {
        pageInfo { hasNextPage endCursor }
        nodes { id path line startLine originalLine originalStartLine diffSide startDiffSide isResolved isOutdated viewerCanResolve viewerCanUnresolve
          comments(first: 50) { totalCount nodes { id author { login } body createdAt url diffHunk replyTo { id author { login } } } }
        }
      }
      commits(last: 1) { nodes { commit { statusCheckRollup { state
        contexts(first: 100, after: $checks) {
          pageInfo { hasNextPage endCursor }
          nodes {
            ... on CheckRun {
              id databaseId name status conclusion startedAt completedAt detailsUrl url
              isRequired(pullRequestNumber: $number) annotations { totalCount }
              checkSuite { workflowRun { databaseId workflow { name } } }
            }
            ... on StatusContext { id context state description targetUrl isRequired(pullRequestNumber: $number) }
          }
        }
      } } } }
    }
  }
}]]

function M.trim(text: string): string
	return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

function M.parse(text: string): any
	local value = M.trim(text)
	local repo, number, suffix = string.match(value, "^https://github%.com/([%w_.%-]+/[%w_.%-]+)/pull/(%d+)(.*)$")
	if not repo then
		repo, number = string.match(value, "^([%w_.%-]+/[%w_.%-]+)#(%d+)$")
		suffix = ""
	end
	if not repo or not number or not tonumber(number) or tonumber(number) < 1 or tonumber(number) > 2147483647 then
		return nil
	end
	if (suffix ~= "" and not string.match(suffix, "^[/?#]")) or string.find("/" .. repo .. "/", "/%.%.?/") then
		return nil
	end
	local canonical = string.lower(repo)
	local n = tonumber(number)
	return { repo = canonical, number = n, url = `https://github.com/{canonical}/pull/{n}`, suffix = suffix }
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
	return function(key, force, ...)
		local item = entries[key]
		if item and not force and item.expires > os.time() then return item.data end
		entries[key] = nil
		local data = fetch(...)
		local oldest, count = nil, 0
		for id, other in entries do
			count += 1
			if not oldest or other.expires < entries[oldest].expires then oldest = id end
		end
		if count >= limit then entries[oldest] = nil end
		entries[key] = { data = data, expires = os.time() + seconds }
		return data
	end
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

	local inboxPage = memoize(300, 12, function(filter, after)
		local result = graphql(inbox, { query = "is:pr is:open sort:updated-desc " .. filter, after = after }).search
		return { items = result.nodes, total = result.issueCount, cursor = pageInfo(result), expires = os.time() + 300 }
	end)

	function api.inbox(filter, after, force)
		return inboxPage(filter .. "/" .. (after or ""), force, filter, after)
	end

	local pull = memoize(120, 6, function(ref)
		local owner, name = string.match(ref.repo, "^([^/]+)/(.+)$")
		local vars = { owner = owner, name = name, number = ref.number }
		local function fetch(): any
			local result = graphql(detail, vars)
			local pr = result.repository and result.repository.pullRequest
			if not pr then error("Pull request unavailable. Check the URL and your GitHub access.", 0) end
			return pr
		end
		local pr = fetch()
		local rollup = M.rollup(pr)
		local contexts = rollup and rollup.contexts
		pr.threads = pr.reviewThreads.nodes
		pr.checks = if contexts then contexts.nodes else {}
		local moreThreads, moreChecks = pageInfo(pr.reviewThreads), pageInfo(contexts)
		while moreThreads or moreChecks do
			vars.threads, vars.checks = moreThreads, moreChecks
			local page = fetch()
			if page.headRefOid ~= pr.headRefOid or page.baseRefOid ~= pr.baseRefOid then error("The PR changed while loading. Refresh to review the latest commit.", 0) end
			if moreThreads then
				for _, t in page.reviewThreads.nodes do table.insert(pr.threads, t) end
				moreThreads = pageInfo(page.reviewThreads)
			end
			if moreChecks then
				local nextRollup = M.rollup(page)
				local nextChecks = nextRollup and nextRollup.contexts
				for _, c in (nextChecks and nextChecks.nodes or {}) do table.insert(pr.checks, c) end
				moreChecks = pageInfo(nextChecks)
			end
		end
		local rank = { failed = 1, running = 2, passed = 3, skipped = 4 }
		table.sort(pr.checks, function(a, b)
			local x, y = rank[M.status(a)], rank[M.status(b)]
			if x ~= y then return x < y end
			if a.isRequired ~= b.isRequired then return a.isRequired == true end
			return (a.name or a.context) < (b.name or b.context)
		end)
		table.sort(pr.threads, function(a, b)
			if a.isResolved ~= b.isResolved then return not a.isResolved end
			if a.isOutdated ~= b.isOutdated then return not a.isOutdated end
			return ((a.comments.nodes[1] or {}).createdAt or "") > ((b.comments.nodes[1] or {}).createdAt or "")
		end)
		pr.ref, pr.jobs = ref, {}
		return pr
	end)

	function api.pull(ref, force)
		return pull(ref.url, force, ref)
	end

	local filesFor = memoize(600, 3, function(ref)
		local files = {}
		local pages = decode(run({ "api", "--hostname", "github.com", `repos/{ref.repo}/pulls/{ref.number}/files?per_page=100`, "--paginate", "--slurp" }))
		for _, page in pages do
			for _, file in page do table.insert(files, file) end
		end
		return files
	end)

	function api.files(pr)
		return filesFor(pr.ref.url .. "/" .. pr.headRefOid .. "/" .. pr.baseRefOid, false, pr.ref)
	end

	function api.annotations(ref: any, id: number): any
		return get(`repos/{ref.repo}/check-runs/{id}/annotations?per_page=100`)
	end

	function api.job(ref: any, id: string): any
		return get(`repos/{ref.repo}/actions/jobs/{id}`)
	end

	function api.log(ref: any, id: string): string
		local raw = run({ "api", "--hostname", "github.com", `repos/{ref.repo}/actions/jobs/{id}/logs` })
		return (string.gsub(raw, "\27%[[%d;]*m", ""))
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

	function api.review(pr: any, event: string, text: string, comments: {any})
		local path = `repos/{pr.ref.repo}/pulls/{pr.number}`
		local current = get(path)
		if current.head.sha ~= pr.headRefOid or current.base.sha ~= pr.baseRefOid or current.state ~= "open" then
			error("The pull request changed. Refresh and check the current diff before posting.", 0)
		end
		local data = { commit_id = pr.headRefOid, event = event }
		if text ~= "" then data.body = text end
		if #comments > 0 then data.comments = comments end
		return post(path .. "/reviews", data)
	end

	return api
end

return M
